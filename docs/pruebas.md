# Pruebas de mini-nortelog-k8s

Todas las pruebas se han ejecutado sobre el clúster real que crea
`k3d/cluster.yaml` en WSL2 (Debian 13) con Docker 29.10.2, k3d v5.9.0 y K3s
v1.35.5. Las capturas son transcripciones literales de la terminal: los
comandos y la salida son los que se ejecutaron, sin retoques.

Fecha de las pruebas: **14 de diciembre de 2026**.

| # | Prueba | Qué demuestra | Resultado |
| --- | --- | --- | --- |
| 1 | Autorreparación | El Deployment repone un Pod borrado | ✅ |
| 2 | Reparto de carga | El Service reparte entre los 3 Pods de Envíos | ✅ |
| 3 | Escalado | Envíos pasa de 3 a 5 y vuelve a 2 réplicas | ✅ |
| 4 | Actualización y vuelta atrás | `rollout` y `rollout undo` sin cortes | ✅ |
| 5 | Caída de un nodo | La web y Envíos siguen; Adminer se recupera solo | ✅ |
| 6 | Persistencia en tres niveles | Pod, `stop`/`start` y `destroy` | ✅ |
| 7 | Reconstrucción total | De cero a las 3 URLs, con tiempos | ✅ |

Antes de empezar, el estado de partida:

```bash
$ make status
```

```
NAME                       READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/adminer    1/1     1            1           4m30s
deployment.apps/envios     3/3     3            3           4m30s
deployment.apps/postgres   1/1     1            1           4m29s
deployment.apps/web        2/2     2            2           4m29s

NAME               TYPE        CLUSTER-IP       PORT(S)
service/adminer    ClusterIP   10.43.26.226     8080/TCP
service/envios     ClusterIP   10.43.2.133      80/TCP
service/postgres   ClusterIP   10.43.247.140    5432/TCP
service/web        ClusterIP   10.43.183.232    80/TCP
```

---

## 1. Autorreparación: si se borra un Pod de la web, el Deployment crea otro

**Qué se prueba:** que el controlador del Deployment mantiene el número de
réplicas deseado aunque un Pod desaparezca.

Los dos Pods de la web están repartidos entre dos nodos:

![Autorreparación](img/01-autorreparacion.png)

```bash
kubectl -n mini-nortelog get pods -l app=web -o wide
kubectl -n mini-nortelog delete pod web-646579b7d9-d5sk5
kubectl -n mini-nortelog get pods -l app=web -o wide
kubectl -n mini-nortelog get events --sort-by=.lastTimestamp | tail -5
```

**Qué ha pasado:** al borrar `web-646579b7d9-d5sk5`, el ReplicaSet vio que
faltaba una réplica y creó `web-646579b7d9-42jxz` en otro nodo. El evento
`SuccessfulCreate` lo confirma. Mientras el nuevo Pod arrancaba, el otro seguía
atendiendo: la web nunca dejó de responder (HTTP 200). No se reinicia nada a
mano: Kubernetes compara el estado deseado con el real y actúa.

---

## 2. Reparto de carga entre los tres Pods de Envíos

**Qué se prueba:** que el Service reparte las peticiones entre los 3 Pods y no
siempre responde el mismo.

![Reparto de carga](img/02-reparto-de-carga.png)

```bash
for i in $(seq 1 9); do
  curl -s -H "Host: envios.nortelog.localhost" http://localhost:8080/ \
    | awk '/Hostname:/ {print $2}'
done
```

**Qué ha pasado:** de 9 peticiones, 3 las atendió cada Pod. Como `whoami`
devuelve su propio nombre en la cabecera `Hostname:`, se ve el reparto real que
hace `kube-proxy` sobre los endpoints del Service (round-robin). Los 3 Pods
están además en nodos distintos (server, agent-0 y agent-1), así que el reparto
también cruza nodos.

---

## 3. Escalado de Envíos: de 3 a 5 réplicas y vuelta a 2

**Qué se prueba:** que el número de réplicas se cambia en caliente y el
Deployment crea o destruye Pods hasta alcanzarlo.

![Escalado](img/03-escalado.png)

```bash
kubectl -n mini-nortelog scale deployment envios --replicas=5
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog get pods -l app=envios
kubectl -n mini-nortelog scale deployment envios --replicas=2
kubectl -n mini-nortelog get pods -l app=envios
```

**Qué ha pasado:** en unos segundos pasó de 3 a 5 Pods y, al bajar a 2, los
sobrantes entraron en `Terminating`. En el momento de la captura se ve el
cambio a mitad: unos `Running` y otros `Terminating`. Después se devolvió el
Deployment a las **3 réplicas** que declara `k8s/envios/deployment.yaml`, porque
el objetivo de la prueba era observar el escalado, no cambiar el estado
deseado del repositorio.

---

## 4. Actualización de versión y vuelta atrás

**Qué se prueba:** que un cambio de imagen se despliega de forma progresiva y
que `kubectl rollout undo` vuelve a la versión anterior.

![Rollout y undo](img/04-rollout-y-undo.png)

```bash
kubectl -n mini-nortelog set image deployment/envios whoami=traefik/whoami:v1.11.0
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog rollout undo deployment/envios
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog rollout history deployment/envios
```

**Qué ha pasado:** el Deployment creó un ReplicaSet nuevo con `v1.11.0` y fue
sustituyendo Pods uno a uno (rolling update). Tardó **30,8 s** y en ningún
momento se quedó sin réplicas disponibles. `rollout undo` volvió al ReplicaSet
anterior (`v1.10.3`) en otros ~30 s. El historial conserva las dos revisiones.

---

## 5. Caída de un nodo: `k3d node stop` y `k3d node start`

**Qué se prueba:** qué sigue respondiendo cuando desaparece un worker, qué se
recupera solo y cuánto tarda.

### Antes de la caída

En `agent-1` vivía el Pod de Adminer; la web y Envíos tenían Pods repartidos
entre los tres nodos y PostgreSQL estaba en el server:

![Caída del nodo](img/05a-nodo-caido.png)

```bash
kubectl get nodes
kubectl -n mini-nortelog get pods -o wide
k3d node stop k3d-mini-nortelog-agent-1
```

### Durante la caída

![Sondeo y evacuación](img/05b-nodo-caido-sondeo.png)

| Momento | Web | Envíos | Adminer | Nodo `agent-1` |
| --- | --- | --- | --- | --- |
| +5 s | 200 | 200 | error de conexión | aún `Ready` (estado cacheado) |
| +45 s | 200 | 200 | 503 | `NotReady` |
| +5 min | 200 | 200 | 503 | `NotReady`, Pods evacuados |
| +5 min 57 s | 200 | 200 | 200 | `NotReady` |

**Qué sigue respondiendo:** la web y Envíos, porque tenían Pods en otros nodos
y porque **Traefik está fijado al nodo server** (`k8s/system/traefik-helmchartconfig.yaml`).
Si el controlador de Ingress hubiera estado en `agent-1`, las tres URLs habrían
dejado de responder: es el primer detalle que descubrí al probar esta caída.

**Qué se recupera solo:** Adminer. Al cabo de ~5 minutos, el taint
`node.kubernetes.io/unreachable:NoExecute` expulsa el Pod del nodo caído y el
Deployment lo recrea en `agent-0`. Tardó **5 min 57 s** en volver a responder
(5 min de tolerancia por defecto + arranque del Pod). El evento
`TaintManagerEviction` lo deja claro.

**Qué *no* se recuperaría solo:** un Pod con un PVC de `local-path`. En una
ejecución anterior, con PostgreSQL en `agent-1`, el Pod nuevo se quedó
`Pending`: el PersistentVolume de `local-path` lleva `nodeAffinity` al nodo
donde nació y no puede montarse en otro. Es la prueba de que el
almacenamiento local no es alta disponibilidad.

### Vuelta del nodo

![Nodo recuperado](img/05c-nodo-recuperado.png)

```bash
k3d node start k3d-mini-nortelog-agent-1
kubectl -n mini-nortelog wait --for=condition=available deployment --all
make test
```

**Cuánto tarda:** el nodo volvió a `Ready` en **5 segundos** y los cuatro
Deployments quedaron disponibles al instante. Las 3 URLs respondían.

> **Nota de entorno:** al arrancar el nodo, K3s puede fallar con
> `too many open files` si el equipo tiene el límite de inotify bajo
> (`fs.inotify.max_user_instances=128` es el valor por defecto). Se soluciona
> subiéndolo (`sudo sysctl -w fs.inotify.max_user_instances=8192`). Está
> documentado en `runbooks/RB-01-despliegue-desde-cero.md`.

---

## 6. Persistencia en tres niveles

**Qué se prueba:** hasta dónde llegan los datos de PostgreSQL cuando el
almacenamiento es `local-path` y los nodos son contenedores de Docker.

El motivo tiene una respuesta muy concreta: `local-path` crea un directorio
**dentro del contenedor de cada nodo** y lo monta como `hostPath`.

```bash
$ docker exec k3d-mini-nortelog-agent-0 ls -1 /var/lib/rancher/k3s/storage
pvc-947fe807-caf9-4c8f-8c58-8312f6d09666_mini-nortelog_postgres-data
```

Eso explica los tres resultados.

### a) Se borra el Pod de PostgreSQL

![Persistencia tras borrar el Pod](img/06a-persistencia-pod.png)

```bash
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U nortelog -d nortelog <<'SQL'
CREATE TABLE envios (
    id      serial PRIMARY KEY,
    codigo  text NOT NULL,
    destino text NOT NULL,
    estado  text NOT NULL
);
INSERT INTO envios (codigo, destino, estado) VALUES
    ('NL-1001', 'A Coruña', 'en reparto'),
    ('NL-1002', 'Vigo',     'entregado'),
    ('NL-1003', 'Lugo',     'en tránsito');
SELECT * FROM envios;
SQL

kubectl -n mini-nortelog delete pod -l app=postgres
kubectl -n mini-nortelog rollout status deployment/postgres
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
```

**Resultado:** las 3 filas siguen ahí. El Pod se recrea
(`postgres-775c688746-725hr`), pero monta **el mismo PVC**, que sigue `Bound` al mismo PersistentVolume. El
ciclo de vida del Pod y el del volumen son independientes.

### b) `make stop` y `make start`

![Persistencia tras stop y start](img/06b-persistencia-stop-start.png)

```bash
make stop
k3d cluster list
make start
kubectl -n mini-nortelog wait --for=condition=available deployment --all
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U nortelog -d nortelog -c "SELECT * FROM envios;"
```

**Resultado:** las 3 filas siguen ahí. `k3d cluster stop` **para** los
contenedores pero no los borra: el directorio
`/var/lib/rancher/k3s/storage/…` sigue en el sistema de ficheros del
contenedor. Los Pods aparecen con `RESTARTS` incrementado porque el contenedor
de PostgreSQL se ha reiniciado al arrancar el nodo, pero los datos son los
mismos.

### c) `make destroy` y `make cluster deploy`

Las capturas de este apartado son las de la [prueba 7](#7-reconstrucción-total-desde-un-clúster-borrado),
que hizo exactamente esa secuencia.

```bash
make destroy
make cluster images secret deploy test
kubectl -n mini-nortelog exec -i deploy/postgres -- psql -U nortelog -d nortelog -c '\dt'
```

**Resultado:** `Did not find any relations.` La tabla ha desaparecido.
`k3d cluster delete` borra los contenedores de los nodos, y con ellos el
directorio donde vivían los datos. El PVC nuevo se aprovisiona vacío. **Esto no
es un fallo del despliegue: es la consecuencia de usar almacenamiento local sin
réplicas ni copias de seguridad.**

### Resumen

| Nivel | Qué ocurre | ¿Sobreviven los datos? | Motivo |
| --- | --- | --- | --- |
| **a) Borrar el Pod** | El Deployment recrea el Pod | ✅ Sí | El PVC y el PV son independientes del Pod |
| **b) `make stop` / `make start`** | Se paran y arrancan los contenedores de los nodos | ✅ Sí | Los contenedores no se borran; su disco sigue ahí |
| **c) `make destroy` + `make cluster deploy`** | Se borran los nodos y se crean otros | ❌ No | Los datos vivían dentro de los contenedores borrados |

En un clúster real con una StorageClass de red (Ceph, Longhorn, EBS) el nivel
(c) también perdería el PVC si se borra el clúster, pero (b) estaría garantizado
y la pérdida de un nodo **no** perdería los datos: el volumen se montaría en
otro nodo. Esa es la diferencia entre persistencia y alta disponibilidad.

---

## 7. Reconstrucción total desde un clúster borrado

**Qué se prueba:** que el repositorio es reproducible. Desde cero hasta las 3
URLs funcionando.

![Reconstrucción: destroy, cluster e imágenes](img/07a-reconstruccion.png)

![Reconstrucción: deploy, test y datos](img/07b-reconstruccion.png)

```bash
make destroy
make cluster
make images
make secret
make deploy
make test
```

| Paso | Tiempo |
| --- | --- |
| `make destroy` | 5,2 s |
| `make cluster` | 27,1 s |
| `make images` (guardar e importar) | 36,6 s |
| `make secret` | 0,2 s |
| `make deploy` | 2 min 24,7 s |
| `make test` | 0,04 s |
| **Total** | **214 s (3 min 34 s)** |

**Por qué tarda eso:** el despliegue se lleva la mayor parte porque espera a
que los Pods estén listos. En esta ejecución el aprovisionamiento del PVC de
`local-path` tardó casi dos minutos en los que el Pod de PostgreSQL estuvo
`Pending`, y `make deploy` (correctamente) no dio el despliegue por terminado
hasta que estuvo disponible.

Sin `make images`, hay que sumar la descarga de las imágenes desde Docker Hub,
que en esta red tardó varios minutos por imagen: en una ejecución anterior el
total fue de 562 s. La pipeline de GitHub Actions no necesita `make images`
porque los runners descargan de Docker Hub rápidamente.

**Conclusión:** un clon del repositorio se levanta en **menos de 4 minutos** con
las imágenes en local, y el resultado es idéntico: mismos objetos, mismas
etiquetas, mismas URLs.
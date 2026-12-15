# 02 · Arquitectura y diseño técnico

Este documento explica cómo está construido mini-nortelog-k8s: qué piezas hay,
cómo se comunican, dónde se guardan los datos y por qué se tomaron las
decisiones principales. Los manifiestos concretos están en `k8s/` y las
decisiones razonadas en [adr/](adr/).

## 1. Vista de contexto: host y clúster

El proyecto tiene dos niveles. En el **host** se ejecutan Docker, k3d y un
contenedor que hace de loadbalancer; dentro de ese contenedor vive el
**clúster** de K3s, con tres nodos que también son contenedores.

```
┌─ Host (WSL2 · Debian 13 · Docker 29.10.2) ─────────────────────────────┐
│                                                                        │
│   navegador o curl ──► localhost:8080                                  │
│                            │                                           │
│                            ▼                                           │
│           ┌───────────────────────────────┐                            │
│           │ k3d-mini-nortelog-serverlb    │  HAProxy                   │
│           │ puerto 80 del contenedor      │  publica el 8080 del host  │
│           └───────────────┬───────────────┘                            │
│                           │ red Docker                                 │
└───────────────────────────┼────────────────────────────────────────────┘
                            ▼
```

El puerto **8080 del host** se publica en el **80 del loadbalancer** mediante
`ports: 8080:80` en `k3d/cluster.yaml`. Ese loadbalancer reenvía al Service de
Traefik que K3s instala en el clúster.

## 2. Nodos y reparto de cargas

| Nodo | Rol | Qué ejecuta |
| --- | --- | --- |
| `k3d-mini-nortelog-server-0` | control-plane | API, scheduler, controller-manager, etcd; Traefik (fijado con `nodeSelector`); en la ejecución documentada, también PostgreSQL |
| `k3d-mini-nortelog-agent-0` | worker | Pods de web, envíos y Adminer según el scheduler |
| `k3d-mini-nortelog-agent-1` | worker | Pods de web, envíos y Adminer según el scheduler |

```
┌─ clúster k3d · K3s v1.35.5 ────────────────────────────────────────────┐
│                                                                        │
│  ┌─ server-0 (control-plane) ─┐  ┌─ agent-0 ────────┐  ┌─ agent-1 ───┐ │
│  │ kube-apiserver            │  │                  │  │             │ │
│  │ scheduler, controller     │  │  web · envios    │  │ web · envios│ │
│  │ Traefik (Ingress) ◄───────┼──┤  adminer         │  │ adminer     │ │
│  │ postgres                  │  │                  │  │             │ │
│  └───────────────────────────┘  └──────────────────┘  └─────────────┘ │
│                                                                        │
│  Ingress nortelog ──┬──► service web      ──► 2 Pods nginx             │
│                     ├──► service envios   ──► 3 Pods whoami            │
│                     └──► service adminer  ──► 1 Pod Adminer ──► service│
│                                                                postgres│
│                                                                   │    │
│                                              PVC postgres-data ◄──┘    │
│                                              (1 GiB, local-path)       │
└────────────────────────────────────────────────────────────────────────┘
```

Matices importantes:

- **Traefik es el único componente con ubicación fija.** Un
  `HelmChartConfig` lo selecciona al nodo con rol `control-plane`. El resto de
  Pods los coloca el scheduler y pueden moverse entre ejecuciones.
- **El Pod de PostgreSQL está atado a su nodo por el volumen.** Aunque el
  scheduler quiera moverlo, el PV de `local-path` tiene `nodeAffinity` al nodo
  donde se creó. Es la diferencia entre persistencia y alta disponibilidad.
- **La web y Envíos tienen réplicas en varios nodos**, así que la caída de un
  agente no las deja sin servicio (prueba 5).

## 3. Componentes

| Componente | Objetos | Imagen | Réplicas | Puerto del Service | Almacenamiento |
| --- | --- | --- | --- | --- | --- |
| Web | ConfigMap, Deployment, Service | `nginx:1.27.3` | 2 | 80 | ConfigMap montado en solo lectura |
| Envíos | Deployment, Service | `traefik/whoami:v1.10.3` | 3 | 80 | — |
| PostgreSQL | Deployment, Service, PVC | `postgres:16.4` | 1 | 5432 | PVC `postgres-data` de 1 GiB |
| Adminer | Deployment, Service | `adminer:4.8.1` | 1 | 8080 | — |
| Ingress | Ingress `nortelog` | — | — | — | — |
| Sistema | HelmChartConfig | — | — | — | — |

### 3.1 Web (`k8s/web/`)

- `configmap.yaml` contiene `index.html`, la página corporativa con el nombre
  de la empresa, el autor y la fecha.
- El Deployment monta el ConfigMap en `/usr/share/nginx/html` en **solo
  lectura**; el contenedor no necesita escribir nada.
- Dos réplicas con `readinessProbe` y `livenessProbe` HTTP en `/`.
- Límites: 200m de CPU y 128Mi de memoria por Pod; peticiones: 50m y 64Mi.
- El Service es `ClusterIP` en el puerto 80 y selecciona `app: web`.

Cambiar el HTML es cambiar el ConfigMap y reiniciar el Deployment
(`kubectl rollout restart deployment/web`) para que todas las réplicas sirvan
la versión nueva a la vez.

### 3.2 Envíos (`k8s/envios/`)

- `traefik/whoami` devuelve información de la petición y de su propio Pod,
  incluida la cabecera `Hostname:`. Sirve para ver el reparto de carga real.
- Tres réplicas, puerto 80, `WHOAMI_PORT_NUMBER=80`.
- Sondas HTTP en `/` con umbral de fallo 3.
- El Service es `ClusterIP` en el puerto 80 y selecciona `app: envios`.

### 3.3 PostgreSQL (`k8s/postgres/`)

- Una réplica. La estrategia es **`Recreate`**, no `RollingUpdate`, porque el
  PVC es `ReadWriteOnce` y dos Pods no pueden montarlo a la vez.
- Las credenciales llegan con `envFrom.secretRef` desde
  `postgres-credentials`; el manifiesto no contiene ninguna.
- `PGDATA=/var/lib/postgresql/data/pgdata`: una subcarpeta dentro del volumen.
  Así `initdb` no se queja si el punto de montaje contiene `lost+found` u otros
  ficheros.
- Sondas `pg_isready` con el usuario y la base del Secret.
- El Service `postgres` (ClusterIP, 5432) es el nombre que usa Adminer; el DNS
  interno de Kubernetes lo resuelve aunque el Pod cambie de IP.

### 3.4 Adminer (`k8s/adminer/`)

- Una réplica, puerto 8080.
- `ADMINER_DEFAULT_SERVER=postgres` rellena el campo «Servidor» del formulario.
- Sondas HTTP en `/`.
- El Service es `ClusterIP` en el puerto 8080; el Ingress lo publica.

### 3.5 Ingress (`k8s/ingress.yaml`)

Un único objeto `Ingress` llamado `nortelog`, con `ingressClassName: traefik` y
tres reglas:

| Host | Path | Service | Puerto |
| --- | --- | --- | --- |
| `web.nortelog.localhost` | `/` (Prefix) | `web` | 80 |
| `envios.nortelog.localhost` | `/` (Prefix) | `envios` | 80 |
| `adminer.nortelog.localhost` | `/` (Prefix) | `adminer` | 8080 |

No se instala ningún controlador de Ingress: K3s ya trae Traefik.

### 3.6 Sistema (`k8s/system/`)

`traefik-helmchartconfig.yaml` es un `HelmChartConfig` en `kube-system` que
añade un `nodeSelector` al chart de Traefik para fijarlo al nodo
`control-plane`. Se aplica aparte porque no pertenece al namespace
`mini-nortelog` y conviene que esté antes que las cargas. La historia está en
el [ADR-004](adr/004-traefik-fijado-al-server.md).

## 4. Flujo de una petición

Ejemplo con la web:

```
navegador
   │  GET http://web.nortelog.localhost:8080/
   ▼
127.0.0.1:8080                     *.localhost resuelve a 127.0.0.1
   │
   ▼
k3d-mini-nortelog-serverlb         contenedor HAProxy, puerto 80
   │
   ▼
Traefik (kube-system, server-0)    lee la cabecera Host
   │  Ingress nortelog: web.nortelog.localhost → service web:80
   ▼
Service web (ClusterIP)            kube-proxy elige un endpoint Ready
   │
   ▼
Pod web (nginx)                    responde 200 con el index.html
```

Paso a paso:

1. El sistema resuelve `*.localhost` a `127.0.0.1`; no hace falta `/etc/hosts`.
2. El cliente conecta al puerto 8080 del host.
3. Docker lo publica en el puerto 80 del contenedor `serverlb`.
4. El loadbalancer lo reenvía al Service de Traefik dentro del clúster.
5. Traefik compara la cabecera `Host` con las reglas del Ingress.
6. Si coincide, envía la petición al Service indicado (`web`, `envios` o
   `adminer`).
7. `kube-proxy` reparte entre los endpoints Ready; un Pod fuera de servicio no
   recibe tráfico.
8. El Pod responde. En el caso de Adminer, además abre una conexión a
   `postgres:5432` usando el DNS del clúster.

`make test` hace lo mismo pero con `curl -H "Host: ..." http://localhost:8080/`,
para no depender de la resolución de nombres al comprobar las URLs.

## 5. Red

| Recurso | Tipo | Puerto | Destino |
| --- | --- | --- | --- |
| Host | Docker | 8080 | contenedor `serverlb` |
| `serverlb` | HAProxy | 80 | Service de Traefik |
| `web` | ClusterIP | 80 | Pods nginx:80 |
| `envios` | ClusterIP | 80 | Pods whoami:80 |
| `adminer` | ClusterIP | 8080 | Pod Adminer:8080 |
| `postgres` | ClusterIP | 5432 | Pod PostgreSQL:5432 |

- **DNS externo:** los tres nombres terminan en `.localhost`, que navegadores
  y sistemas modernos resuelven a `127.0.0.1`.
- **DNS interno:** CoreDNS resuelve `postgres` al Service del mismo nombre.
  Adminer nunca usa una IP.
- **Sin TLS:** el Ingress solo tiene reglas HTTP. Añadir HTTPS exigiría
  certificados y un dominio real o `cert-manager` con un emisor de pruebas.
- **Sin NetworkPolicy:** todos los Pods pueden hablar entre sí. En producción
  se limitaría el tráfico a lo necesario (por ejemplo, solo Adminer → postgres).

## 6. Almacenamiento

```
PVC postgres-data (1Gi, RWO, local-path)
        │
        ▼
PV pvc-…  en /var/lib/rancher/k3s/storage/… del nodo
        │
        ▼
/var/lib/postgresql/data/pgdata  (PGDATA)
```

- **`local-path`** es la StorageClass que trae K3s. Crea un directorio dentro
  del contenedor del nodo y lo monta como `hostPath`.
- **`ReadWriteOnce`**: el volumen solo puede montarse en un nodo a la vez. Por
  eso PostgreSQL usa `Recreate`.
- **`nodeAffinity`**: el PV queda atado al nodo donde nació. Si ese nodo
  desaparece, el Pod no puede montarse en otro y se queda `Pending`.
- **`PGDATA` en subcarpeta**: evita problemas con `lost+found` y deja la raíz
  del volumen para lo que decida la imagen.

| Acción | ¿Sobreviven los datos? | Motivo |
| --- | --- | --- |
| Borrar el Pod de PostgreSQL | Sí | El PVC y el PV son independientes del Pod |
| `make stop` / `make start` | Sí | Los contenedores de los nodos no se borran |
| `make destroy` | No | Se borran los nodos y su sistema de ficheros |

La prueba 6 de [pruebas.md](pruebas.md#6-persistencia-en-tres-niveles) lo
demuestra con capturas.

## 7. Configuración y secretos

| Dato | Dónde vive | Quién lo usa |
| --- | --- | --- |
| HTML de la web | ConfigMap `web-html` | Deployment `web` (volumen) |
| Usuario, contraseña y base | Secret `postgres-credentials` | Deployment `postgres` (`envFrom`) |
| Servidor de Adminer | Variable `ADMINER_DEFAULT_SERVER` | Deployment `adminer` |
| Puerto del host | `k3d/cluster.yaml` y `PORT` del Makefile | k3d y `make test` |
| Credenciales de desarrollo | `.env` (ignorado por Git) | `make secret` |

El flujo de las credenciales es deliberadamente corto:

```
.env  ──make secret──►  Secret postgres-credentials  ──envFrom──►  Pod postgres
```

- `.env` está en `.gitignore`; `.env.example` solo tiene un valor de mentira.
- `make secret` crea el namespace si falta y aplica el Secret con
  `kubectl create secret ... --dry-run=client -o yaml | kubectl apply -f -`.
- gitleaks revisa todo el historial en cada ejecución de la pipeline.
- Cambiar la contraseña en el `.env` no cambia la de PostgreSQL ya inicializado:
  hay que actualizarla también dentro de la base. El procedimiento está en
  [04-operacion.md](04-operacion.md#5-cambios-de-configuración).

## 8. Etiquetas y convenciones

Todos los objetos del namespace llevan:

```yaml
labels:
  app: <componente>
  part-of: mini-nortelog
```

- `app` coincide con el selector de cada Deployment y Service.
- `part-of` agrupa todo el proyecto y permite filtrar con
  `kubectl -n mini-nortelog get all -l part-of=mini-nortelog`.
- `scripts/check-labels.sh` comprueba ambas etiquetas y que ninguna imagen use
  `latest` ni carezca de etiqueta. La pipeline lo ejecuta en cada PR.

Otras convenciones:

- Nombres en minúsculas y sin prefijos innecesarios (`web`, `envios`).
- Todas las imágenes con versión fija y `imagePullPolicy: IfNotPresent` para
  aprovechar las imágenes importadas con `make images`.
- Todos los contenedores declaran `requests` y `limits`.
- Todos llevan sonda de disponibilidad y de vida, salvo los objetos que no son
  contenedores.
- Un `kustomization.yaml` por aplicación; el de la raíz agrupa todo y fija el
  namespace.

## 9. Capacidad

| Deployment | Réplicas | CPU (request / limit) | Memoria (request / limit) |
| --- | --- | --- | --- |
| web | 2 | 50m / 200m por Pod | 64Mi / 128Mi por Pod |
| envios | 3 | 25m / 100m por Pod | 32Mi / 64Mi por Pod |
| postgres | 1 | 100m / 500m | 256Mi / 512Mi |
| adminer | 1 | 25m / 100m | 64Mi / 128Mi |
| **Total** | **7 Pods** | **300m / 1300m** | **544Mi / 1088Mi** |

Los totales son la suma de peticiones y límites declarados; a ellos se suman
los componentes del sistema (K3s, Traefik, CoreDNS) y el propio Docker. Por eso
el README recomienda unos **2 GB de RAM libres**. No hay `HorizontalPodAutoscaler`:
el escalado es manual y se practica en la prueba 3.

## 10. Decisiones de diseño

| ADR | Decisión | Consecuencia principal |
| --- | --- | --- |
| [001](adr/001-k3d.md) | k3d como clúster local | Tres nodos reales, rápido y reproducible; sin HA del host |
| [002](adr/002-kustomize.md) | Kustomize en lugar de Helm o `apply` suelto | Manifiestos legibles y agrupados por app; sin plantillas |
| [003](adr/003-secretos-fuera-de-git.md) | Secret creado desde `.env` | Nada sensible en Git; hay que ejecutar `make secret` |
| [004](adr/004-traefik-fijado-al-server.md) | Traefik en el control-plane | El Ingress sobrevive a la caída de un agente |
| [005](adr/005-local-path.md) | `local-path` como almacenamiento | Persistencia sencilla; sin HA ni réplicas |

## 11. Estructura de Kustomize

```
k8s/
├── kustomization.yaml          # namespace + web + envios + postgres + adminer + ingress
├── namespace.yaml
├── ingress.yaml
├── web/
│   ├── kustomization.yaml
│   ├── configmap.yaml
│   ├── deployment.yaml
│   └── service.yaml
├── envios/
│   ├── kustomization.yaml
│   ├── deployment.yaml
│   └── service.yaml
├── postgres/
│   ├── kustomization.yaml
│   ├── deployment.yaml
│   ├── service.yaml
│   └── pvc.yaml
├── adminer/
│   ├── kustomization.yaml
│   ├── deployment.yaml
│   └── service.yaml
└── system/
    ├── kustomization.yaml
    └── traefik-helmchartconfig.yaml
```

Orden de aplicación en `make deploy`:

```bash
kubectl apply -k k8s/system/   # fija Traefik antes de publicar nada
kubectl apply -k k8s/          # namespace y las cuatro aplicaciones
```

Kustomize no genera valores ni secretos: solo agrupa y fija el namespace. La
única plantilla del proyecto es el chart de Traefik que ya instala K3s, y se
configura con `HelmChartConfig`.

## 12. Modos de fallo previstos

| Fallo | Comportamiento esperado | Evidencia |
| --- | --- | --- |
| Se borra un Pod de la web | El Deployment crea otro; la web sigue por la otra réplica | Prueba 1 |
| Se cae un agente | Web y Envíos siguen; Adminer se recrea en otro nodo tras la tolerancia | Prueba 5 |
| Se cae el nodo con el PV | PostgreSQL queda `Pending` hasta que vuelva el nodo | Limitación de `local-path` |
| Falta el Secret | El Pod de PostgreSQL no arranca (`CreateContainerConfigError`) | Diagnóstico de RB-01 |
| Se borra el clúster | Se pierden los datos; hay que repetir `make cluster secret deploy` | Prueba 6c |
| Una imagen no está disponible | `ImagePullBackOff`; usar `make images` | RB-01 |
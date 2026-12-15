# 04 · Operación y mantenimiento

Esta guía cubre el día a día del proyecto: cómo mirar el estado, escalar,
actualizar, diagnosticar y hacer copias de seguridad. Para el despliegue inicial
está [03-despliegue.md](03-despliegue.md); para una urgencia, el
[RB-01](../runbooks/RB-01-despliegue-desde-cero.md).

## 1. Comandos de uso diario

| Comando | Para qué |
| --- | --- |
| `make status` | Deployments, Services, Pods, PVC e Ingress del namespace |
| `make test` | Comprueba las tres URLs con `curl` |
| `make urls` | Recuerda las URLs |
| `make start` / `make stop` | Arranca o para el clúster conservando los datos |
| `make deploy` | Reaplica el estado declarado en `k8s/` |

Comandos de Kubernetes que se usan a menudo:

```bash
kubectl -n mini-nortelog get pods -o wide
kubectl -n mini-nortelog get events --sort-by=.lastTimestamp | tail -20
kubectl -n mini-nortelog logs -l app=web --tail=50
kubectl -n mini-nortelog logs -l app=postgres --tail=50
kubectl -n mini-nortelog describe pod -l app=postgres
kubectl -n mini-nortelog get endpoints
```

## 2. Observación del estado

Una revisión rápida debe mirar cinco cosas:

| Señal | Valor sano | Si no lo es |
| --- | --- | --- |
| `READY` de los Pods | Igual al número de réplicas (`2/2`, `3/3`, `1/1`) | Sondas, imagen o recursos |
| `RESTARTS` | 0 o bajo y estable | `CrashLoopBackOff`, `describe`, `logs --previous` |
| `STATUS` | `Running` | `Pending`, `ImagePullBackOff`, `CreateContainerConfigError` |
| `Endpoints` de los Services | Al menos una IP por Service | El selector no coincide o los Pods no están Ready |
| PVC | `Bound` | StorageClass o `nodeAffinity` |

```bash
kubectl -n mini-nortelog get deploy,svc,pods,pvc,ingress -o wide
kubectl -n mini-nortelog get endpoints web envios adminer postgres
```

Los eventos del namespace son la fuente más útil cuando algo acaba de fallar:

```bash
kubectl -n mini-nortelog get events --sort-by=.lastTimestamp | tail -20
```

## 3. Escalado

El escalado es manual. Ejemplo con Envíos:

```bash
kubectl -n mini-nortelog scale deployment/envios --replicas=5
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog get pods -l app=envios -o wide
```

Para volver al estado declarado:

```bash
kubectl -n mini-nortelog scale deployment/envios --replicas=3
# o, más seguro, reaplicar el repositorio:
make deploy
```

> El número de réplicas del manifiesto es la fuente de verdad. Un `scale`
> manual se pierde en el siguiente `kubectl apply -k`; si el cambio debe
> durar, se edita `k8s/envios/deployment.yaml` y se pasa por el PR.

No hay `HorizontalPodAutoscaler` porque el clúster no tiene `metrics-server` y
el objetivo era practicar el escalado manual (prueba 3). Añadirlo sería el
siguiente paso para un entorno con carga variable.

## 4. Actualizar una aplicación

### 4.1 Cambio planificado (recomendado)

1. Edita la imagen o la configuración en `k8s/`.
2. Crea una rama, commit y Pull Request.
3. Espera a que la pipeline valide y despliegue en un clúster limpio.
4. Fusiona y ejecuta `make deploy` en local.
5. Comprueba `make test`, los logs y el historial:

```bash
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog rollout history deployment/envios
make test
```

El Deployment hace un **rolling update**: crea Pods nuevos, espera a que estén
Ready y retira los viejos. Con las réplicas actuales y los valores por defecto
(`maxSurge` 25 %, `maxUnavailable` 25 %), la web y Envíos no se quedan sin
ningún Pod disponible.

### 4.2 Ensayo rápido y vuelta atrás

Para probar una versión sin tocar el repositorio:

```bash
kubectl -n mini-nortelog set image deployment/envios whoami=traefik/whoami:v1.11.0
kubectl -n mini-nortelog rollout status deployment/envios
kubectl -n mini-nortelog rollout undo deployment/envios
kubectl -n mini-nortelog rollout status deployment/envios
```

`rollout undo` recupera el ReplicaSet anterior. Si el cambio ya está en Git, la
vuelta atrás de verdad es un commit que revierte el cambio y un `make deploy`.

### 4.3 PostgreSQL

La estrategia de PostgreSQL es `Recreate`, así que actualizar su imagen implica
un corte breve: primero se para el Pod, luego se crea el nuevo. Es inevitable
con un PVC `ReadWriteOnce` y conviene hacerlo en una ventana de mantenimiento.
Antes de actualizar, haz una copia lógica (apartado 7).

## 5. Cambios de configuración

### 5.1 HTML de la web

```bash
# edita k8s/web/configmap.yaml
kubectl apply -k k8s/
kubectl -n mini-nortelog rollout restart deployment/web
kubectl -n mini-nortelog rollout status deployment/web
```

El reinicio no es estrictamente necesario para que el volumen se actualice,
pero sí para garantizar que las dos réplicas sirven la misma versión al mismo
tiempo.

### 5.2 Credenciales de PostgreSQL

Cambiar el `.env` y ejecutar `make secret` **no cambia la contraseña de una base
ya inicializada**: la imagen de PostgreSQL solo usa `POSTGRES_PASSWORD` la
primera vez que crea el directorio de datos. Para rotarla de verdad:

1. Cambia la contraseña dentro de la base:

```bash
kubectl -n mini-nortelog exec -it deploy/postgres -- psql -U nortelog -d nortelog
```

```sql
ALTER USER nortelog WITH PASSWORD 'nueva_contrasena_larga';
\q
```

2. Actualiza `.env` con la misma contraseña.
3. Recrea el Secret y reinicia el Pod:

```bash
make secret
kubectl -n mini-nortelog rollout restart deployment/postgres
kubectl -n mini-nortelog rollout status deployment/postgres
```

4. Comprueba con `make test` y con Adminer.

Si el Pod no arranca tras el cambio, revisa que el Secret y el `.env` coinciden
y que la contraseña de la base es la nueva.

### 5.3 Puerto del host

El mapeo `8080:80` está en `k3d/cluster.yaml`. Cambiarlo exige recrear el
clúster (el mapeo de puertos no se modifica en caliente), y eso borra los datos:

```bash
make destroy
# edita k3d/cluster.yaml y PORT en el Makefile
make cluster secret deploy test
```

Si solo es un conflicto puntual, es más rápido parar el otro proceso o
`make stop`.

## 6. Diagnóstico

### 6.1 En sesenta segundos

```bash
make status
kubectl -n mini-nortelog get pods -o wide
kubectl -n mini-nortelog get events --sort-by=.lastTimestamp | tail -20
kubectl -n mini-nortelog get endpoints
kubectl -n mini-nortelog logs -l app=<componente> --tail=50
kubectl -n mini-nortelog describe pod -l app=<componente>
make test
```

### 6.2 Tabla de síntomas

| Síntoma | Causa probable | Comprobación | Solución |
| --- | --- | --- | --- |
| `404` de Traefik | Host o path incorrecto; Ingress sin aplicar | `kubectl get ingress` y `describe ingress nortelog` | Usar el host exacto; `make deploy` |
| `503` | Service sin endpoints; Pods no Ready | `get endpoints`, `get pods` | `describe`, `logs`, revisar sondas |
| `000` o conexión rechazada | Clúster parado; 8080 ocupado; `serverlb` caído | `k3d cluster list`, `ss -ltnp \| grep 8080` | `make start`; liberar el puerto |
| `ImagePullBackOff` | Imagen o etiqueta inexistente; red lenta | `describe pod` | Corregir la etiqueta; `make images` |
| `Pending` | Sin recursos, o PVC atado a un nodo caído | `describe pod`, `get pvc` | Liberar recursos; arrancar el nodo |
| `CreateContainerConfigError` | Falta el Secret | `describe pod` | `make secret` y reiniciar |
| `CrashLoopBackOff` | Error de la aplicación o configuración | `logs --previous` | Corregir la causa; `rollout undo` |
| `too many open files` en `docker logs` | Límite de `inotify` del host | `docker logs k3d-mini-nortelog-agent-1` | Subir `fs.inotify.max_user_instances` |
| `make cluster` falla con «Bind for 0.0.0.0:8080 failed» | Otro proceso usa el 8080 | `ss -ltnp \| grep ':8080 '` | Pararlo o cambiar el puerto |
| Adminer no conecta | Servidor distinto de `postgres`; credenciales mal | Formulario y `describe secret` | Servidor `postgres`; credenciales del `.env` |
| El Ingress desaparece al caer un agente | Traefik no está fijado al server | `kubectl -n kube-system get pods -o wide -l app.kubernetes.io/name=traefik` | Aplicar `k8s/system/` |

Para el detalle de cada caso, consulta el
[RB-01](../runbooks/RB-01-despliegue-desde-cero.md).

## 7. Copias de seguridad

### 7.1 Qué se guarda y qué no

- **No hay copias automáticas.** `make destroy` borra el PVC y los datos.
- **`make stop` no borra nada**: los contenedores de los nodos se conservan.
- Una copia lógica con `pg_dump` guarda tablas y datos, pero no usuarios,
  roles ni la configuración del servidor.

### 7.2 Copia lógica

```bash
mkdir -p ~/backups
kubectl -n mini-nortelog exec deploy/postgres -- \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' \
  > ~/backups/nortelog-$(date +%F-%H%M).dump
```

El formato `-Fc` es comprimido y permite restaurar con `pg_restore`. Para una
copia en texto plano (legible y versionable, pero más voluminosa):

```bash
kubectl -n mini-nortelog exec deploy/postgres -- \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
  > ~/backups/nortelog-$(date +%F-%H%M).sql
```

### 7.3 Restauración

```bash
kubectl -n mini-nortelog exec -i deploy/postgres -- \
  sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' \
  < ~/backups/nortelog-2026-12-14-1800.dump
```

Comprueba las tablas:

```bash
kubectl -n mini-nortelog exec deploy/postgres -- \
  sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "\dt"'
```

Haz una prueba de restauración de vez en cuando: una copia que nunca se ha
restaurado no es una copia fiable. El `.gitignore` excluye `backup-*.sql` para
que no se suban por accidente.

### 7.4 Copia del volumen

Copiar el directorio del PVC con `docker cp` mientras PostgreSQL está en marcha
puede producir una copia inconsistente. Si se necesita una copia física, se
para el Pod o el clúster, se copia y se vuelve a arrancar. Para el día a día,
la copia lógica es suficiente.

## 8. Mantenimiento del repositorio

- **Rama por cambio**, commit convencional y Pull Request.
- **La pipeline es obligatoria**: valida YAML, esquemas, secretos, etiquetas y
  despliega en un clúster limpio.
- **Tags y releases** por hito, con notas que expliquen el cambio.
- **`scripts/check-labels.sh`** debe seguir pasando: etiquetas `app`/`part-of`
  e imágenes con versión fija.
- **El `.env` no se toca en Git**; solo se actualiza `.env.example` si cambian
  los nombres de las variables.

### 8.1 Actualizar versiones

Checklist al subir K3s, k3d, kubectl o una imagen:

1. Cambiar la versión en `k3d/cluster.yaml` (K3s) y en el `Makefile`
   (imágenes) y en los manifiestos que correspondan.
2. Actualizar las variables `env` de `.github/workflows/ci.yml`.
3. Actualizar README y documentación.
4. Ejecutar `./scripts/check-labels.sh`.
5. Pasar la pipeline.
6. Recrear el clúster desde cero y repetir `make test` y las pruebas que
   afecten al cambio.

### 8.2 Cuándo actualizar un ADR

Un ADR no se reescribe: se añade otro que lo sustituya y se marca el anterior
como «sustituido». Por ejemplo, migrar a Longhorn invalidaría el
[ADR-005](adr/005-local-path.md) y merecería un ADR-006.

## 9. Apagado y arranque

Apagado ordenado:

```bash
# opcional: copia de seguridad
make stop
k3d cluster list          # el clúster aparece parado
ss -ltn | grep ':8080 ' || echo "8080 libre"
```

`make stop` para los contenedores de los nodos, libera la memoria y el puerto
8080, y conserva los datos. Al volver:

```bash
make start
kubectl -n mini-nortelog wait --for=condition=available deployment --all
make test
```

Si el equipo se ha reiniciado, el contexto de kubectl puede seguir apuntando al
clúster: compruébalo con `kubectl config current-context`. Si el clúster no
existe (porque se borró), hay que repetir el despliegue completo.

> No uses `make destroy` como si fuera un apagado: borra los datos del PVC.
> Para conservarlos, siempre `make stop`.

## 10. Referencias

- Despliegue: [03-despliegue.md](03-despliegue.md)
- Pruebas: [pruebas.md](pruebas.md)
- Arquitectura: [02-arquitectura.md](02-arquitectura.md)
- Runbook: [RB-01](../runbooks/RB-01-despliegue-desde-cero.md)
- Decisiones: [adr/](adr/)
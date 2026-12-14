# RB-01 · Despliegue desde cero

Runbook para levantar mini-nortelog-k8s en un equipo nuevo, verificar que todo
funciona y saber qué hacer si algo falla.

- **Ámbito**: entorno local (Windows 11 + WSL2/Ubuntu) y CI.
- **Duración esperada**: 3-5 minutos con las imágenes en caché, 10-15 minutos
  si hay que descargarlas todas.
- **Requisitos**: Docker en marcha, k3d v5.9.0, kubectl v1.37.3, make y curl.

---

## 1. Preparación

```bash
git clone https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env
```

Edita `.env` si quieres cambiar usuario, contraseña o nombre de la base de datos:

```
POSTGRES_USER=nortelog
POSTGRES_PASSWORD=una_contrasena_larga
POSTGRES_DB=nortelog
```

Comprueba que el puerto 8080 está libre:

```bash
ss -ltnp | grep ':8080 ' || echo "8080 libre"
```

Si lo ocupa otro contenedor, páralo (`docker stop <nombre>`) o cambia el puerto
en `k3d/cluster.yaml` y en `PORT` del Makefile.

## 2. Crear el clúster

```bash
make cluster
```

Salida esperada (resumen):

```
INFO  Creating node 'k3d-mini-nortelog-server-0'
INFO  Creating node 'k3d-mini-nortelog-agent-0'
INFO  Creating node 'k3d-mini-nortelog-agent-1'
INFO  Creating LoadBalancer 'k3d-mini-nortelog-serverlb'
INFO  Cluster 'mini-nortelog' created successfully!
```

Verificación:

```bash
kubectl get nodes
# NAME                       STATUS   ROLES                  AGE   VERSION
# k3d-mini-nortelog-agent-0  Ready    <none>                 30s   v1.35.5+k3s1
# k3d-mini-nortelog-agent-1  Ready    <none>                 30s   v1.35.5+k3s1
# k3d-mini-nortelog-server-0 Ready    control-plane,master   40s   v1.35.5+k3s1
```

## 3. Crear el Secret y desplegar

```bash
make secret deploy
```

`make secret` crea el namespace si no existe y el Secret
`postgres-credentials` a partir de `.env` con `kubectl create secret`.
`make deploy` aplica `k8s/` con Kustomize y espera a que los cuatro Deployments
estén listos.

## 4. Verificar las URLs

```bash
make test
```

```
  OK    http://web.nortelog.localhost:8080/ (NorteLog)
  OK    http://envios.nortelog.localhost:8080/ (Hostname:)
  OK    http://adminer.nortelog.localhost:8080/ (Adminer)

Las 3 URLs responden correctamente.
```

En Windows, abre esas mismas URLs en el navegador. Los nombres `*.localhost`
resuelven a 127.0.0.1 sin tocar `hosts`.

## 5. Estado y operación

```bash
make status          # deployments, services, pods, pvc e ingress
make stop            # para el clúster (libera memoria)
make start           # lo arranca otra vez
make destroy         # lo borra (y borra los datos del PVC local)
```

---

## Diagnóstico rápido

### La web devuelve 404 de Traefik

El Ingress no tiene regla para ese host o no está aplicado:

```bash
kubectl -n mini-nortelog get ingress
kubectl -n mini-nortelog describe ingress nortelog
```

Recuerda usar el puerto 8080 y el host correcto:

```bash
curl -H "Host: web.nortelog.localhost" http://localhost:8080/
```

### La web devuelve 503

El Service no tiene endpoints: los Pods no están Ready.

```bash
kubectl -n mini-nortelog get endpoints web
kubectl -n mini-nortelog get pods -l app=web
kubectl -n mini-nortelog logs -l app=web --tail=50
```

### PostgreSQL no arranca

```bash
kubectl -n mini-nortelog describe pod -l app=postgres | tail -20
kubectl -n mini-nortelog logs -l app=postgres --tail=50
```

- `CreateContainerConfigError` → falta el Secret: `make secret`.
- `Pending` con evento `waiting for a volume` → el PVC no se ha provisionado;
  comprueba `kubectl get storageclass` (debe existir `local-path`).
- `Pending` con `nodeAffinity` → el PV de `local-path` está atado a un nodo que
  no está disponible; arranca el nodo (`k3d node start k3d-mini-nortelog-agent-1`).

### Adminer no conecta con PostgreSQL

En el formulario, el campo **Servidor** debe ser `postgres` (el nombre del
Service), el usuario y la base de datos los del `.env`, y la contraseña la del
`.env`. Comprueba que el Secret coincide:

```bash
kubectl -n mini-nortelog get secret postgres-credentials -o jsonpath='{.data.POSTGRES_DB}' | base64 -d; echo
```

### `make deploy` falla por timeout

Suele ser una descarga lenta de imágenes. Reintenta con las imágenes ya
importadas:

```bash
make images
make deploy
```

### Un nodo no arranca: `too many open files` en `docker logs`

K3s puede fallar al arrancar un nodo si el equipo tiene el límite de inotify
bajo (el valor por defecto de WSL es 128 instancias) y hay otros contenedores
consumiéndolas:

```bash
docker logs k3d-mini-nortelog-agent-1 | grep -i "too many open files"
```

Solución (permanente, en `/etc/sysctl.d/99-inotify.conf`):

```bash
sudo sysctl -w fs.inotify.max_user_instances=8192
sudo sysctl -w fs.inotify.max_user_watches=524288
```

Y vuelve a arrancar el nodo:

```bash
k3d node start k3d-mini-nortelog-agent-1
```

### `make cluster` falla: "Bind for 0.0.0.0:8080 failed"

Otro proceso ocupa el puerto 8080:

```bash
sudo ss -ltnp | grep ':8080 '
```

Libéralo o cambia el puerto en `k3d/cluster.yaml`.

---

## Vuelta atrás

Para volver a un despliegue conocido:

```bash
kubectl -n mini-nortelog rollout undo deployment/envios
make deploy            # reaplica el estado declarado en k8s/
make destroy && make cluster secret deploy test   # entorno completamente limpio
```

> El Secret no está en Git: tras `make destroy` hay que ejecutar siempre
> `make secret` antes de `make deploy`.
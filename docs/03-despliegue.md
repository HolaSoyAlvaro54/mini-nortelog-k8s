# 03 · Guía de despliegue

Esta guía reproduce el proyecto desde un equipo limpio. Está probada en WSL2
(Debian 13) con Docker 29.10.2, k3d v5.9.0 y kubectl v1.37.3. La pipeline usa
kubectl v1.35.5, la misma versión que K3s.

## 1. Antes de empezar

| Herramienta | Versión probada | Comprobación |
| --- | --- | --- |
| Docker | 29.10.2 | `docker version` |
| k3d | v5.9.0 | `k3d version` |
| kubectl | v1.37.3 | `kubectl version --client` |
| make | 4.3 | `make --version` |
| curl | 8.x | `curl --version` |

Recursos recomendados: **2 GB de RAM libres** y **2 GB de disco**. El puerto
**8080** del host debe estar libre.

```bash
docker version --format '{{.Server.Version}}'
k3d version
kubectl version --client
make --version | head -1
ss -ltnp | grep ':8080 ' || echo "8080 libre"
```

Si el 8080 está ocupado, páralo (`docker stop <nombre>`) o cambia el puerto en
`k3d/cluster.yaml` y en la variable `PORT` del Makefile.

## 2. Clonar y preparar las credenciales

```bash
git clone https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env
```

El `.env` tiene tres variables que se convierten en el Secret de PostgreSQL:

| Variable | Ejemplo | Uso |
| --- | --- | --- |
| `POSTGRES_USER` | `nortelog` | Usuario de la base |
| `POSTGRES_PASSWORD` | `ejemplo_cambia_esta_contrasena` | Contraseña; cámbiala |
| `POSTGRES_DB` | `nortelog` | Nombre de la base |

Comprueba que Git lo ignora:

```bash
git check-ignore -v .env
# .gitignore:2:.env	.env
```

> El `.env.example` tiene una contraseña de mentira a propósito. Nunca subas el
> `.env` real: gitleaks lo detectaría en la pipeline.

## 3. Crear el clúster

```bash
make cluster
```

Esto ejecuta `k3d cluster create --config k3d/cluster.yaml`, que define:

- nombre `mini-nortelog`, **1 server y 2 agents**;
- imagen de K3s fijada: `rancher/k3s:v1.35.5-k3s1`;
- publicación `8080:80` en el loadbalancer;
- `ulimits nofile` a 65536 para evitar `too many open files`;
- espera máxima de 180 s y cambio del contexto de kubectl a `k3d-mini-nortelog`.

Salida esperada (resumida):

```
INFO  Creating node 'k3d-mini-nortelog-server-0'
INFO  Creating node 'k3d-mini-nortelog-agent-0'
INFO  Creating node 'k3d-mini-nortelog-agent-1'
INFO  Creating LoadBalancer 'k3d-mini-nortelog-serverlb'
INFO  Cluster 'mini-nortelog' created successfully!
```

Verificación:

```bash
kubectl config current-context   # k3d-mini-nortelog
kubectl get nodes
# NAME                       STATUS   ROLES                  AGE   VERSION
# k3d-mini-nortelog-agent-0  Ready    <none>                 30s   v1.35.5+k3s1
# k3d-mini-nortelog-agent-1  Ready    <none>                 30s   v1.35.5+k3s1
# k3d-mini-nortelog-server-0 Ready    control-plane,master   40s   v1.35.5+k3s1
```

## 4. Crear el Secret

```bash
make secret
```

El objetivo:

1. comprueba que existe `.env` y que las tres variables no están vacías;
2. crea el namespace `mini-nortelog` si no existe;
3. crea o actualiza `postgres-credentials` con `kubectl create secret ...
   --dry-run=client -o yaml | kubectl apply -f -`.

Verificación:

```bash
kubectl -n mini-nortelog describe secret postgres-credentials
# Name:         postgres-credentials
# Namespace:    mini-nortelog
# Type:         Opaque
# Data
# ====
# POSTGRES_DB:       8 bytes
# POSTGRES_PASSWORD: 31 bytes
# POSTGRES_USER:     8 bytes
```

El Secret no está en Git. Después de `make destroy` hay que volver a crearlo.

## 5. Desplegar

```bash
make deploy
```

El objetivo hace, en este orden:

1. comprueba que existe el Secret y aborta con un mensaje claro si falta;
2. aplica `k8s/system/` (el `HelmChartConfig` de Traefik);
3. aplica `k8s/` con Kustomize (namespace, cuatro aplicaciones e Ingress);
4. espera el `rollout` de los cuatro Deployments, con un máximo de 300 s cada
   uno;
5. espera a que todos estén disponibles y muestra las URLs.

Salida final esperada:

```
deployment.apps/web condition met
deployment.apps/envios condition met
deployment.apps/postgres condition met
deployment.apps/adminer condition met

Todo listo. Abre en el navegador:
  Web      http://web.nortelog.localhost:8080
  Envíos   http://envios.nortelog.localhost:8080
  Adminer  http://adminer.nortelog.localhost:8080
```

Comprueba el estado:

```bash
make status
# deployments, services, pods, pvc e ingress del namespace
```

Si las imágenes tardan en descargarse, `make deploy` seguirá esperando hasta
300 s. En redes lentas, usa `make images` antes (apartado 7).

## 6. Verificar las tres URLs

```bash
make test
```

```
  OK    http://web.nortelog.localhost:8080/ (NorteLog)
  OK    http://envios.nortelog.localhost:8080/ (Hostname:)
  OK    http://adminer.nortelog.localhost:8080/ (Adminer)

Las 3 URLs responden correctamente.
```

`make test` usa `curl` con la cabecera `Host` contra `localhost:8080`, así que
no depende de la resolución de `*.localhost`. Para probar a mano:

```bash
curl -s http://web.nortelog.localhost:8080/ | head
curl -s http://envios.nortelog.localhost:8080/ | grep Hostname
```

En el navegador, las tres URLs funcionan sin tocar `/etc/hosts`.

### Adminer

1. Abre <http://adminer.nortelog.localhost:8080>.
2. Sistema: **PostgreSQL**. Servidor: **postgres**.
3. Usuario, contraseña y base de datos: los del `.env`.

Para tener datos con los que probar:

```sql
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
```

## 7. Imágenes en local (red lenta o sin red)

```bash
make images
```

Descarga las cuatro imágenes, las guarda en `.images/` (ignorado por Git) y las
importa al clúster con `k3d image import --mode direct`. Así los Pods no
dependen de Docker Hub al arrancar. Es el paso que hace que la reconstrucción
complete baje de 562 s a 214 s.

Las imágenes están fijadas en el Makefile y en los manifiestos:

```
nginx:1.27.3
traefik/whoami:v1.10.3
postgres:16.4
adminer:4.8.1
```

## 8. Pipeline de CI

El workflow `.github/workflows/ci.yml` se ejecuta en cada push a `main`, en cada
Pull Request y a mano (`workflow_dispatch`).

| Job | Qué hace | Para qué |
| --- | --- | --- |
| `validar` | yamllint, kubeconform, gitleaks y `scripts/check-labels.sh` | Detectar YAML mal formado, objetos inválidos, secretos e imágenes sin versión |
| `desplegar` | Crea k3d, `make secret ENV_FILE=.env.example`, `make deploy`, `make test` | Demostrar que el repositorio se levanta desde cero |

Detalles:

- `validar` usa `fetch-depth: 0` para que gitleaks revise **todo** el historial.
- `desplegar` depende de `validar`; si la validación falla, no se despliega.
- El clúster se borra siempre (`if: always()`), aunque falle un paso.
- `concurrency` cancela ejecuciones antiguas de la misma rama.
- Permisos: solo `contents: read`.
- Versiones fijadas en `env`: k3d v5.9.0, kubectl v1.35.5, kubeconform v0.6.7,
  gitleaks 8.21.2 y yamllint 1.35.1.
- No se usa `make images`: el runner descarga de Docker Hub rápidamente.

La ejecución de referencia en `main` es **49286352457**, con **1 min 21 s** y
resultado verde. El job `desplegar` crea un clúster limpio, aplica `k8s/`,
comprueba las tres URLs y lo borra.

Equivalencia local de las validaciones (si tienes las herramientas):

```bash
yamllint -c .yamllint.yml .
kubeconform -strict -summary -ignore-missing-schemas $(find k8s -type f -name '*.yaml')
gitleaks detect --source . --config .gitleaks.toml --redact
./scripts/check-labels.sh
```

La pipeline descarga versiones fijas de estas herramientas; no hace falta
instalarlas para desplegar.

## 9. Parar, arrancar y borrar

| Comando | Qué hace | ¿Datos? | ¿Puerto 8080? |
| --- | --- | --- | --- |
| `make stop` | Para los contenedores de los nodos | Se conservan | Se libera |
| `make start` | Los vuelve a arrancar | Se conservan | Se ocupa |
| `make destroy` | Borra el clúster y sus volúmenes | Se pierden | Se libera |

Después de un reinicio del equipo, el clúster no arranca solo:

```bash
make start
kubectl -n mini-nortelog wait --for=condition=available deployment --all
make test
```

Si en lugar de pararlo quieres empezar de cero:

```bash
make destroy
make cluster secret deploy test
```

> `make destroy` borra también el Secret, porque vive en el clúster. Hay que
> ejecutar `make secret` otra vez.

## 10. Tiempos medidos

| Paso | Tiempo | Notas |
| --- | --- | --- |
| `make destroy` | 5,2 s | — |
| `make cluster` | 27,1 s | Tres nodos |
| `make images` | 36,6 s | Guardar e importar |
| `make secret` | 0,2 s | — |
| `make deploy` | 2 min 24,7 s | El PVC tardó casi 2 min en aprovisionarse |
| `make test` | 0,04 s | — |
| **Total** | **214 s** | 3 min 34 s |

Sin `make images`, la descarga desde Docker Hub elevó el total a 562 s en una
ejecución anterior. La pipeline tarda 1 min 21 s porque el runner tiene buena
red y no importa imágenes.

## 11. Checklist de despliegue

- [ ] Docker está en marcha.
- [ ] El puerto 8080 está libre.
- [ ] Existe `.env` con las tres variables y Git lo ignora.
- [ ] `kubectl get nodes` muestra 3 nodos `Ready`.
- [ ] El Secret existe y tiene las tres claves.
- [ ] Los cuatro Deployments están disponibles.
- [ ] El PVC `postgres-data` está `Bound`.
- [ ] El Ingress tiene las tres reglas.
- [ ] `make test` devuelve tres `OK`.
- [ ] Adminer conecta con `postgres` y las credenciales del `.env`.
- [ ] `docs/pruebas.md` se puede abrir con sus capturas.

## 12. Si algo falla

| Síntoma | Dónde mirar |
| --- | --- |
| `make cluster` falla por el puerto 8080 | [04-operacion.md](04-operacion.md#6-diagnóstico) y RB-01 |
| Un nodo no arranca (`too many open files`) | [RB-01](../runbooks/RB-01-despliegue-desde-cero.md) |
| La web da 404 o 503 | [04-operacion.md](04-operacion.md#6-diagnóstico) |
| PostgreSQL no arranca | [RB-01](../runbooks/RB-01-despliegue-desde-cero.md) |
| Adminer no conecta | Servidor `postgres`, credenciales del `.env` y Secret |
| `make deploy` agota el tiempo | `make images` y repetir, o revisar `kubectl get events` |
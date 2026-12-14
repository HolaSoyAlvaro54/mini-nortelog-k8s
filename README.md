# mini-nortelog-k8s

Versión reducida de los servicios de **NorteLog** (web corporativa, seguimiento
de envíos, PostgreSQL y Adminer) desplegada en un clúster local de Kubernetes
creado con **k3d**: un servidor y dos agentes, todo definido como código y
levantado con tres comandos.

[![CI](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/actions/workflows/ci.yml)
[![Última versión](https://img.shields.io/github/v/release/HolaSoyAlvaro54/mini-nortelog-k8s?display_name=tag&sort=semver)](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/latest)
[![Licencia MIT](https://img.shields.io/badge/licencia-MIT-blue.svg)](LICENSE)

```bash
cp .env.example .env
make cluster secret deploy test
```

*Reduced version of a fictional logistics company's services — web, shipment
tracking, PostgreSQL and Adminer — running on a local k3d cluster (1 server,
2 agents). Everything is declarative, pinned by version and reproducible from
an empty machine with three commands.*

> **NorteLog es una empresa ficticia.** Este repositorio es un trabajo de
> clase de 2.º de ASIR: no hay datos reales, ni clientes, ni servidores de
> producción. El escenario sirve para practicar un despliegue completo en
> Kubernetes con evidencias reales.

---

## 1. Qué es

NorteLog es una empresa de logística inventada para este proyecto. De todos sus
sistemas se han reducido cuatro piezas que, juntas, permiten practicar lo que
pide un despliegue real:

| Servicio | Qué hace | Imagen |
| --- | --- | --- |
| **Web** | Página corporativa con el nombre de la empresa, el autor y la fecha | `nginx:1.27.3` + ConfigMap |
| **Envíos** | Seguimiento de paquetes simulado; responde con el hostname del Pod que atiende la petición | `traefik/whoami:v1.10.3` |
| **PostgreSQL** | Base de datos de los envíos, con datos persistentes | `postgres:16.4` |
| **Adminer** | Interfaz web para consultar la base de datos | `adminer:4.8.1` |

Las tres URLs del proyecto, publicadas por un único Ingress de Traefik:

| URL | Servicio |
| --- | --- |
| <http://web.nortelog.localhost:8080> | Web corporativa |
| <http://envios.nortelog.localhost:8080> | Seguimiento de envíos |
| <http://adminer.nortelog.localhost:8080> | Adminer |

No hace falta tocar `/etc/hosts`: `*.localhost` resuelve a `127.0.0.1` en
navegadores y sistemas modernos.

Lo que este repositorio demuestra, en una frase: **un clúster de Kubernetes con
aplicación, base de datos, ingress, secretos fuera de Git, pipeline de CI y
pruebas de resiliencia, reproducible desde cero.**

---

## 2. Arquitectura

El proyecto tiene dos niveles: el **host** (tu máquina con Docker) y el
**clúster** (los tres nodos de K3s dentro de contenedores).

### Nivel 1 · el host

```
┌─ Host (WSL2 · Debian 13 · Docker 29.10.2) ─────────────────────────────┐
│                                                                        │
│   navegador ──► localhost:8080                                        │
│                      │                                                 │
│                      ▼                                                 │
│         ┌───────────────────────────┐                                  │
│         │ k3d-mini-nortelog-serverlb│  contenedor con HAProxy          │
│         │         (puerto 80)       │  publica el 8080 del host        │
│         └─────────────┬─────────────┘                                  │
│                       │ red Docker                                     │
└───────────────────────┼────────────────────────────────────────────────┘
                        ▼
```

### Nivel 2 · el clúster `mini-nortelog`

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

Detalles que importan:

- **Traefik está fijado al nodo `server-0`** con un `HelmChartConfig`
  (`k8s/system/`). Sin eso, el controlador de Ingress podía caer en un agente y
  las tres URLs dejaban de responder al apagar ese nodo. Se descubrió probando
  la caída de un nodo (prueba 5).
- **Adminer se conecta a PostgreSQL por el nombre del Service** (`postgres`),
  no por IP: así el DNS interno de Kubernetes resuelve aunque el Pod cambie.
- **La contraseña de PostgreSQL vive en un Secret**, creado con
  `kubectl create secret` a partir de un `.env` que no se sube a Git.
- **El PVC usa `local-path`**, la StorageClass que trae K3s. Es cómoda para
  practicar, pero ata el volumen a un nodo: está explicado en las limitaciones.

---

## 3. Tecnologías

| Pieza | Versión | Para qué |
| --- | --- | --- |
| [k3d](https://k3d.io) | v5.9.0 | Crea el clúster de K3s con contenedores Docker |
| [K3s](https://k3s.io) | v1.35.5-k3s1 | Distribución ligera de Kubernetes |
| [kubectl](https://kubernetes.io/docs/reference/kubectl/) | v1.37.3 | Cliente de la API |
| [Kustomize](https://kustomize.io) | integrado en kubectl | Agrupa los manifiestos por aplicación |
| [Traefik](https://traefik.io) | incluido en K3s | Ingress controller |
| [nginx](https://nginx.org) | 1.27.3 | Servidor de la web |
| [traefik/whoami](https://github.com/traefik/whoami) | v1.10.3 | Servicio de envíos simulado |
| [PostgreSQL](https://www.postgresql.org) | 16.4 | Base de datos |
| [Adminer](https://www.adminer.org) | 4.8.1 | Administración de la base de datos por web |
| [GitHub Actions](https://github.com/features/actions) | — | CI: validar manifiestos y desplegar en un k3d limpio |
| [yamllint](https://yamllint.readthedocs.io) · [kubeconform](https://github.com/yannh/kubeconform) · [gitleaks](https://gitleaks.io) | 1.35.1 · 0.6.7 · 8.21.2 | Validación de YAML, esquemas de Kubernetes y secretos |

Todas las imágenes están fijadas por versión: **ninguna usa `latest`**. Lo
comprueba `scripts/check-labels.sh` y lo repite la pipeline.

---

## 4. Requisitos

Probado en **WSL2 (Debian 13)** con Docker 29.10.2, pero debería funcionar en
cualquier Linux con Docker.

| Herramienta | Versión probada | Comprobación |
| --- | --- | --- |
| Docker | 29.10.2 | `docker version` |
| k3d | v5.9.0 | `k3d version` |
| kubectl | v1.37.3 | `kubectl version --client` |
| make | 4.3 | `make --version` |
| curl | 8.x | `curl --version` |

Recursos: unos **2 GB de RAM libres** para el clúster y **2 GB de disco** para
imágenes y volumen. El puerto **8080** tiene que estar libre en el host.

---

## 5. Cómo levantarlo

### Camino rápido

```bash
git clone https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s.git
cd mini-nortelog-k8s
cp .env.example .env          # cambia la contraseña si quieres
make cluster secret deploy test
```

Al terminar, `make test` imprime:

```
  OK    http://web.nortelog.localhost:8080/ (NorteLog)
  OK    http://envios.nortelog.localhost:8080/ (Hostname:)
  OK    http://adminer.nortelog.localhost:8080/ (Adminer)

Las 3 URLs responden correctamente.
```

### Paso a paso

```bash
make cluster    # crea el clúster desde k3d/cluster.yaml (1 server, 2 agents)
make secret     # crea el Secret postgres-credentials desde .env
make deploy     # kubectl apply -k k8s/system/ y k8s/, y espera a que esté listo
make test       # comprueba las 3 URLs con curl
make urls       # recuerda las URLs
make status     # deployments, services y pods del namespace
```

Si tu red va lenta con Docker Hub, `make images` descarga las cuatro imágenes
en el host y las importa al clúster con `k3d image import`; así el despliegue
no depende de la red del clúster.

### Apagar, arrancar y borrar

```bash
make stop       # para los contenedores del clúster (los datos se conservan)
make start      # los vuelve a arrancar
make destroy    # borra el clúster, sus nodos y sus datos
```

### Adminer

1. Abre <http://adminer.nortelog.localhost:8080>.
2. Sistema: **PostgreSQL**. Servidor: **postgres**.
3. Usuario, contraseña y base de datos: los de tu `.env`.

La primera vez la base está vacía; puedes crear una tabla de prueba:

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

### Integración continua

Cada push y cada Pull Request ejecutan `.github/workflows/ci.yml`:

- **validar**: yamllint, kubeconform, gitleaks y `scripts/check-labels.sh`.
- **desplegar**: crea un clúster k3d desde `k3d/cluster.yaml`, despliega con
  `kubectl apply -k`, comprueba las tres URLs y borra el clúster.

---

## 6. Estructura

```
.
├── k3d/
│   └── cluster.yaml            # el clúster como código: 1 server, 2 agents, 8080
├── k8s/
│   ├── kustomization.yaml      # agrupa todos los recursos del namespace
│   ├── namespace.yaml
│   ├── ingress.yaml            # un Ingress de Traefik con los 3 hosts
│   ├── web/                    # Deployment (2), Service, ConfigMap con el HTML
│   ├── envios/                 # Deployment (3), Service, sondas HTTP
│   ├── postgres/               # Deployment (1), Service, PVC de 1 GiB
│   ├── adminer/                # Deployment (1), Service
│   └── system/                 # HelmChartConfig: Traefik fijado al server
├── scripts/
│   └── check-labels.sh         # comprueba etiquetas app/part-of e imágenes fijas
├── docs/
│   ├── adr/001-k3d.md          # por qué k3d y no un clúster real
│   ├── pruebas.md              # las 7 pruebas con capturas de terminal
│   └── img/                    # capturas usadas en las pruebas
├── runbooks/
│   └── RB-01-despliegue-desde-cero.md   # qué hacer si algo falla
├── .github/workflows/ci.yml    # pipeline de validación y despliegue
├── .env.example                # plantilla de credenciales (el .env real no se sube)
├── Makefile                    # cluster, secret, deploy, test, images, stop, start, destroy
└── README.md
```

Cada objeto lleva `app: <nombre>` y `part-of: mini-nortelog` en sus etiquetas.
Todos los contenedores declaran `requests` y `limits`.

---

## 7. Pruebas

Las siete pruebas están documentadas con **capturas reales de la terminal** en
**[docs/pruebas.md](docs/pruebas.md)**: comandos, salida literal y qué demuestra
cada una.

| # | Prueba | Resultado |
| --- | --- | --- |
| 1 | [Autorreparación](docs/pruebas.md#1-autorreparación-si-se-borra-un-pod-de-la-web-el-deployment-crea-otro) | Un Pod borrado se recrea solo |
| 2 | [Reparto de carga](docs/pruebas.md#2-reparto-de-carga-entre-los-tres-pods-de-envíos) | 9 peticiones, 3 por Pod |
| 3 | [Escalado](docs/pruebas.md#3-escalado-de-envíos-de-3-a-5-réplicas-y-vuelta-a-2) | 3 → 5 → 2 réplicas |
| 4 | [Rollout y undo](docs/pruebas.md#4-actualización-de-versión-y-vuelta-atrás) | v1.10.3 → v1.11.0 → v1.10.3 |
| 5 | [Caída de un nodo](docs/pruebas.md#5-caída-de-un-nodo-k3d-node-stop-y-k3d-node-start) | Web y Envíos siguen; Adminer vuelve en 5 min 57 s |
| 6 | [Persistencia](docs/pruebas.md#6-persistencia-en-tres-niveles) | Sobrevive al Pod y a `stop`/`start`; no a `destroy` |
| 7 | [Reconstrucción total](docs/pruebas.md#7-reconstrucción-total-desde-un-clúster-borrado) | De cero a las 3 URLs en 214 s |

![Prueba 1: autorreparación](docs/img/01-autorreparacion.png)

---

## 8. Limitaciones

Decisiones conscientes de un laboratorio, no de producción:

- **`local-path` no es alta disponibilidad.** El PersistentVolume queda atado
  al nodo donde nació: si ese nodo cae, el Pod de PostgreSQL no puede montarse
  en otro y se queda `Pending` hasta que el nodo vuelva. Con una StorageClass
  de red (Longhorn, Ceph, EBS) el volumen se movería.
- **`make destroy` borra los datos.** Los nodos son contenedores; su volumen
  vive dentro del contenedor. No hay copias de seguridad automáticas ni
  `backup` en el Makefile.
- **Un solo servidor.** `server-0` es el único nodo de control. Si se cae, la
  API deja de responder. k3d permite crear varios servidores, pero no era el
  objetivo.
- **Sin TLS ni autenticación en el Ingress.** Todo va por HTTP en el puerto
  8080 del host: es un laboratorio local, no un servicio público.
- **Secretos de ejemplo.** `.env.example` tiene una contraseña de mentira a
  propósito; el `.env` real está en `.gitignore` y gitleaks vigila que no se
  cuele.
- **Sin métricas ni logs centralizados.** No hay Prometheus, Grafana ni Loki:
  para diagnosticar se usan `kubectl describe`, `kubectl logs` y los eventos.
- **Adminer sin autenticación propia.** Quien llega a la URL ve el formulario
  de acceso a la base de datos. En producción iría detrás de autenticación.

---

## 9. Aprendizajes

Lo que me llevo de este proyecto, en orden de importancia:

1. **Kubernetes no «arregla» el almacenamiento.** Lo que más me costó entender
   fue la diferencia entre persistencia y alta disponibilidad: el PVC sobrevive
   al Pod, pero con `local-path` no sobrevive a la pérdida del nodo. Verlo en
   vivo (prueba 6) vale más que leerlo diez veces.
2. **El Ingress también se cae.** Con Traefik en el nodo caído, las tres URLs
   devolvían `000`. Fijarlo al control-plane con un `HelmChartConfig` fue la
   corrección más útil del proyecto, y salió de una prueba, no de la teoría.
3. **Los contenedores no son máquinas.** `k3d cluster stop` conserva los datos
   porque no borra el contenedor; `k3d cluster delete` sí los borra. Entender
   qué hace cada comando con el disco cambia cómo se diseña la persistencia.
4. **Los límites del sistema importan.** El arranque del nodo fallaba con
   `too many open files` por el límite de `inotify` de WSL, no por Kubernetes.
   Subir el límite y añadir `ulimits` al clúster lo resolvió.
5. **La pipeline encuentra lo que tú no ves.** yamllint, kubeconform y gitleaks
   detectan erratas y secretos antes del `apply`. Además, desplegar en un k3d
   limpio en cada PR demuestra que el repositorio es reproducible, no solo que
   «funciona en mi máquina».
6. **Git ordenado = historia legible.** Una rama y un PR por fase, commits
   convencionales y una release por hito hacen que el repositorio se explique
   solo; el `git log` cuenta el proyecto.

---

## 10. Autor y licencia

**Álvaro González Jabón** — 2.º de ASIR.

- GitHub: [@HolaSoyAlvaro54](https://github.com/HolaSoyAlvaro54)
- Repositorio: <https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s>

Distribuido bajo licencia **MIT**: consulta [LICENSE](LICENSE).

> **Aviso:** NorteLog, sus servicios, sus envíos y sus datos son ficticios y
> forman parte del escenario de un trabajo académico. Cualquier parecido con
> una empresa real es coincidencia.
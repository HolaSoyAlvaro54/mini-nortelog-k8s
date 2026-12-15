# 01 · Memoria del proyecto

| | |
| --- | --- |
| **Título** | mini-nortelog-k8s: despliegue de los servicios de NorteLog en Kubernetes |
| **Autor** | Álvaro González Jabón |
| **Ciclo** | 2.º de ASIR (Administración de Sistemas Informáticos en Red) |
| **Fecha** | 14 de diciembre de 2026 |
| **Versión** | v1.0.0 |
| **Repositorio** | <https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s> |
| **Licencia** | MIT |

## 1. Resumen ejecutivo

**mini-nortelog-k8s** es una versión reducida de los servicios de una empresa
de logística ficticia, NorteLog, desplegada sobre un clúster real de Kubernetes
creado con k3d. El clúster tiene tres nodos (un servidor y dos agentes), y sobre
él corren cuatro servicios: la web corporativa, el seguimiento de envíos, una
base de datos PostgreSQL con almacenamiento persistente y Adminer para
administrarla.

Todo el entorno está definido como código y se levanta con tres comandos:

```bash
cp .env.example .env
make cluster secret deploy test
```

Al terminar, un único Ingress de Traefik publica tres URLs en el puerto 8080
del equipo. La pipeline de GitHub Actions valida los manifiestos, comprueba que
las imágenes llevan versión fija y despliega el proyecto en un clúster k3d
limpio en cada Pull Request.

El resultado es un repositorio reproducible: un clon desde cero llega a las
tres URLs funcionando en **214 segundos** (3 min 34 s) con las imágenes en
local, y las siete pruebas de resiliencia están documentadas con capturas
reales de la terminal en [pruebas.md](pruebas.md).

## 2. Contexto y motivación

NorteLog es una empresa inventada para este trabajo. De todos sus sistemas se
han seleccionado cuatro piezas que, juntas, obligan a resolver los problemas
habituales de un despliegue real: servir contenido estático, atender peticiones
HTTP, guardar datos que sobrevivan a los contenedores y ofrecer una interfaz de
administración para esos datos.

El objetivo no era montar un entorno de producción, sino **demostrar con
evidencias** que se sabe:

- diseñar un despliegue declarativo y reproducible;
- operar un clúster de Kubernetes (escalado, actualizaciones, vuelta atrás);
- entender qué pasa cuando falla un Pod o un nodo;
- separar configuración y secretos del código;
- automatizar la validación y el despliegue con integración continua;
- documentar decisiones, pruebas y operación.

El entorno de trabajo es un portátil con Windows 11 y WSL2 (Debian 13), Docker
29.10.2 y 22 GB de RAM. No hay acceso a un clúster gestionado ni presupuesto
para uno, así que todo se ejecuta en local con k3d. La justificación completa
está en el [ADR-001](adr/001-k3d.md).

## 3. Objetivos

**Objetivo general:** desplegar una aplicación multicomponente en un clúster de
Kubernetes local, con almacenamiento persistente, ingress, integración continua
y pruebas de resiliencia, dejando el proceso documentado y reproducible.

**Objetivos específicos:**

| ID | Objetivo | Evidencia |
| --- | --- | --- |
| OE-1 | Crear un clúster reproducible de 1 server y 2 agents | `k3d/cluster.yaml`, fase 1 |
| OE-2 | Publicar la web corporativa con 2 réplicas | `k8s/web/`, prueba 1 |
| OE-3 | Repartir el servicio de envíos entre 3 réplicas | `k8s/envios/`, prueba 2 |
| OE-4 | Persistir PostgreSQL en un PVC | `k8s/postgres/`, prueba 6 |
| OE-5 | Administrar la base de datos con Adminer | `k8s/adminer/` |
| OE-6 | Publicar las tres URLs con un solo Ingress | `k8s/ingress.yaml` |
| OE-7 | Automatizar validación y despliegue en CI | `.github/workflows/ci.yml` |
| OE-8 | Documentar pruebas, decisiones y operación | `docs/`, `runbooks/` |

**Criterios de éxito:**

| Criterio | Objetivo | Resultado |
| --- | --- | --- |
| URLs en verde | 3 de 3 | 3 de 3 (`make test`) |
| Pruebas documentadas | 7 | 7 con 11 capturas |
| Pipeline | verde en `main` | verde (run 49286352457, 1 min 21 s) |
| Reconstrucción | menos de 5 min | 214 s con imágenes locales |
| Secretos en Git | ninguno | gitleaks sin hallazgos |

## 4. Alcance

**Incluido en el proyecto:**

- clúster k3d declarativo, con versión de K3s fijada;
- cuatro cargas de trabajo con sondas, límites y peticiones de recursos;
- un Ingress de Traefik con tres hosts;
- persistencia con PVC sobre `local-path`;
- gestión de secretos fuera del repositorio;
- ciclo de vida completo con `make` (crear, desplegar, probar, parar, borrar);
- pipeline de validación y despliegue;
- siete pruebas de resiliencia y persistencia con capturas;
- documentación técnica, ADR y runbook.

**Fuera del alcance (decisiones conscientes):**

- alta disponibilidad real del clúster o del almacenamiento;
- TLS, certificados y nombres de dominio públicos;
- autenticación de usuarios en la web o en Adminer;
- métricas, trazas y logs centralizados;
- copias de seguridad automáticas;
- varios entornos (desarrollo, preproducción, producción);
- despliegue en la nube o en un clúster gestionado.

Estas exclusiones están justificadas en el apartado de limitaciones y en los
ADR; no son olvidos, sino el precio de un laboratorio que debe caber en un
portátil y levantarse en minutos.

## 5. Requisitos

### 5.1 Requisitos funcionales

| ID | Requisito | Criterio de aceptación |
| --- | --- | --- |
| RF-01 | La web corporativa muestra NorteLog, el autor y la fecha | HTTP 200 y texto `NorteLog` (`make test`) |
| RF-02 | El servicio de envíos responde e identifica el Pod que atiende | HTTP 200 y cabecera `Hostname:`; 9 peticiones repartidas entre 3 Pods |
| RF-03 | PostgreSQL guarda los datos de forma persistente | La tabla de prueba sobrevive al borrado del Pod y a `stop`/`start` |
| RF-04 | Adminer permite consultar la base de datos | Formulario accesible y conexión con las credenciales del `.env` |
| RF-05 | Un único Ingress publica las tres URLs en el 8080 | Tres reglas y tres respuestas 200 |
| RF-06 | Las credenciales no están en Git | `.env` ignorado, Secret creado con `make secret`, gitleaks limpio |
| RF-07 | El clúster es declarativo: 1 server y 2 agents | `k3d/cluster.yaml`; `kubectl get nodes` muestra 3 nodos `Ready` |
| RF-08 | El ciclo de vida se controla con `make` | `cluster`, `secret`, `deploy`, `test`, `images`, `stop`, `start`, `destroy`, `status`, `urls` |
| RF-09 | La CI valida y despliega en un clúster limpio | Jobs `validar` y `desplegar` en verde |
| RF-10 | Las pruebas están documentadas con capturas | Siete pruebas y 11 imágenes en `docs/` |

### 5.2 Requisitos no funcionales

| ID | Requisito | Cómo se cumple |
| --- | --- | --- |
| RNF-01 | Reproducible | Versiones fijas de k3d, K3s e imágenes; clúster como código; CI desde cero |
| RNF-02 | Rápido de levantar | Menos de 4 minutos con imágenes locales (214 s medidos) |
| RNF-03 | Ligero | Unos 2 GB de RAM y 2 GB de disco; `make stop` libera memoria |
| RNF-04 | Buenas prácticas de Kubernetes | Etiquetas `app`/`part-of`, `requests`/`limits`, sondas y `check-labels.sh` |
| RNF-05 | Seguridad básica | Secretos fuera de Git, gitleaks, ninguna imagen `latest`, `.env.example` sin valor real |
| RNF-06 | Mantenible | Kustomize por aplicación, ADR, runbook y esta documentación |
| RNF-07 | Portable | Linux con Docker; probado en WSL2 (Debian 13) |
| RNF-08 | Documentación en español | README, memoria, guías, pruebas y ADR |

## 6. Metodología y planificación

El proyecto se ha construido de forma **incremental**, con una rama y un Pull
Request por fase. Cada fase termina con la pipeline en verde, el PR fusionado y,
en los hitos importantes, una release con sus notas. Las issues #1 a #7 se
cerraron automáticamente con `Closes #N` en el cuerpo de cada PR.

| Fase | Rama | PR | Release | Contenido |
| --- | --- | --- | --- | --- |
| 1 | `fase/01-cluster` | [#8](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/8) | — | Clúster k3d, ADR-001, script de etiquetas, namespace y kustomization |
| 2 | `fase/02-web` | [#9](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/9) | v0.1.0 | Web en un ConfigMap, Deployment de 2 réplicas y Service |
| 3 | `fase/03-envios` | [#10](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/10) | v0.2.0 | Envíos con `whoami`, 3 réplicas, sondas y Service |
| 4 | `fase/04-postgres` | [#11](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/11) | v0.3.0 | PostgreSQL, Service y PVC de 1 GiB |
| 5 | `fase/05-ingress` | [#12](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/12) | v0.4.0 | Adminer, Ingress de Traefik y Traefik fijado al server |
| 6 | `fase/06-ci` | [#13](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/13) | v0.5.0 | Pipeline `validar` + `desplegar` |
| 7 | `fase/07-docs` | [#14](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/pull/14) | v1.0.0 | README completo, pruebas con capturas y runbook |

Convenciones de Git:

- **Ramas por fase** (`fase/NN-nombre`) y fusión mediante Pull Request.
- **Commits convencionales**: `feat`, `fix`, `docs`, `chore`, `ci`, `perf`.
- **Una release por hito**, con notas que resumen el cambio y las pruebas.
- **Issues cerradas desde el PR**, no a mano.

La pipeline se añadió en la fase 6. Las fases anteriores se validaron a mano
con `kubectl`, `yamllint` y `kubeconform`; desde entonces, cada PR ejecuta las
mismas comprobaciones y un despliegue real.

## 7. Solución técnica

La solución tiene dos niveles: el **host** (Docker, k3d y el loadbalancer) y el
**clúster** (K3s con Traefik, CoreDNS y `local-path`). El detalle completo está
en [02-arquitectura.md](02-arquitectura.md); este es el resumen:

| Servicio | Imagen | Réplicas | Publicación |
| --- | --- | --- | --- |
| Web | `nginx:1.27.3` + ConfigMap | 2 | `web.nortelog.localhost:8080` |
| Envíos | `traefik/whoami:v1.10.3` | 3 | `envios.nortelog.localhost:8080` |
| PostgreSQL | `postgres:16.4` | 1 | Solo interno (ClusterIP 5432) |
| Adminer | `adminer:4.8.1` | 1 | `adminer.nortelog.localhost:8080` |

Decisiones principales:

- **k3d** en lugar de minikube, kind o kubeadm ([ADR-001](adr/001-k3d.md)).
- **Kustomize** para agrupar los manifiestos por aplicación
  ([ADR-002](adr/002-kustomize.md)).
- **Secret creado fuera de Git** a partir de `.env`
  ([ADR-003](adr/003-secretos-fuera-de-git.md)).
- **Traefik fijado al nodo `server-0`** para que el Ingress sobreviva a la
  caída de un agente ([ADR-004](adr/004-traefik-fijado-al-server.md)).
- **`local-path`** como almacenamiento, asumiendo sus límites
  ([ADR-005](adr/005-local-path.md)).

## 8. Resultados

### 8.1 Releases publicadas

| Versión | Contenido |
| --- | --- |
| [v0.1.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v0.1.0) | Clúster k3d y web corporativa |
| [v0.2.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v0.2.0) | Seguimiento de envíos |
| [v0.3.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v0.3.0) | PostgreSQL persistente |
| [v0.4.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v0.4.0) | Adminer e Ingress de Traefik |
| [v0.5.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v0.5.0) | Pipeline de CI |
| [v1.0.0](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v1.0.0) | NorteLog en Kubernetes (versión final) |

### 8.2 Pipeline

- Workflow: `.github/workflows/ci.yml`.
- Se ejecuta en cada push a `main`, en cada Pull Request y a mano.
- `validar`: yamllint, kubeconform, gitleaks y comprobación de etiquetas e
  imágenes fijas.
- `desplegar`: crea un k3d desde `k3d/cluster.yaml`, ejecuta
  `make secret ENV_FILE=.env.example`, `make deploy` y `make test`, y borra el
  clúster siempre, aunque falle.
- Última ejecución de referencia en `main`: **49286352457**, 1 min 21 s, verde.

### 8.3 Pruebas

| # | Prueba | Resultado |
| --- | --- | --- |
| 1 | Autorreparación de un Pod | El Deployment crea otro Pod sin intervención |
| 2 | Reparto de carga | 9 peticiones, 3 por cada Pod de Envíos |
| 3 | Escalado | 3 → 5 → 2 réplicas y vuelta a las 3 declaradas |
| 4 | Rollout y undo | v1.10.3 → v1.11.0 → v1.10.3 sin cortes |
| 5 | Caída de un nodo | Web y Envíos siguen; Adminer vuelve en 5 min 57 s |
| 6 | Persistencia | Sobrevive al Pod y a `stop`/`start`; no a `destroy` |
| 7 | Reconstrucción | De cero a las 3 URLs en 214 s |

Las capturas y el detalle están en [pruebas.md](pruebas.md).

### 8.4 Tiempos medidos

| Paso | Tiempo |
| --- | --- |
| `make destroy` | 5,2 s |
| `make cluster` | 27,1 s |
| `make images` | 36,6 s |
| `make secret` | 0,2 s |
| `make deploy` | 2 min 24,7 s |
| `make test` | 0,04 s |
| **Total** | **214 s (3 min 34 s)** |

En una ejecución sin imágenes en local, la descarga desde Docker Hub elevó el
total a 562 s. La pipeline no necesita `make images` porque los runners de
GitHub descargan rápido.

### 8.5 Otros entregables

- Tablero de proyecto con las siete fases en *Done*:
  <https://github.com/users/HolaSoyAlvaro54/projects/1>
- Perfil de GitHub con el proyecto destacado:
  <https://github.com/HolaSoyAlvaro54/HolaSoyAlvaro54>
- Documentación: README de diez secciones, `docs/pruebas.md` (334 líneas y 11
  capturas) y este conjunto de documentos.

## 9. Dificultades y soluciones

| Problema | Causa | Solución |
| --- | --- | --- |
| `too many open files` al arrancar un nodo | Límite de `inotify` de WSL2 (128 instancias) | `sysctl` a 8192/524288 y `ulimits nofile: 65536` en `k3d/cluster.yaml` |
| Las tres URLs devolvían `000` al caer un agente | Traefik había caído en el nodo detenido | `HelmChartConfig` con `nodeSelector` al control-plane |
| El Pod de PostgreSQL quedaba `Pending` tras perder su nodo | El PV de `local-path` tiene `nodeAffinity` al nodo donde nació | Se documenta como limitación; exige una StorageClass de red |
| Adminer tardaba casi 6 minutos en volver | Tolerancia `NoExecute` de 5 min + arranque del Pod | Se mide y se documenta en la prueba 5 |
| Puerto 8080 ocupado | Otro contenedor o el propio clúster | `make stop` o cambiar el puerto en `k3d/cluster.yaml` y `PORT` |
| Acciones de CI obsoletas | `checkout@v4` y `setup-python@v5` quedaron atrás | Actualizadas a `v5` y `v6` (commit `084e2a1`) |
| El PVC tardó casi 2 min en aprovisionarse | `local-path` crea el volumen en el primer uso | `make deploy` espera; no es un fallo, se refleja en los tiempos |

## 10. Limitaciones y trabajo futuro

Las limitaciones están explicadas en el README y en los ADR. Las más
importantes:

1. **Almacenamiento local sin réplicas.** `local-path` ata el volumen a un
   nodo. Migrar a Longhorn o Ceph daría alta disponibilidad real.
2. **Un solo servidor.** Si `server-0` cae, la API y Traefik dejan de responder.
   Un clúster HA necesita tres servidores o un control plane gestionado.
3. **Sin TLS ni autenticación.** Todo va por HTTP en local; Adminer no tiene
   login propio.
4. **Sin copias de seguridad automáticas.** La guía de operación explica cómo
   hacer un `pg_dump` manual, pero no hay CronJob ni retención.
5. **Sin observabilidad.** No hay Prometheus, Grafana ni Loki; el diagnóstico
   se hace con `kubectl`.
6. **Sin despliegue progresivo.** Los Deployment usan la estrategia por
   defecto; no hay canary ni blue-green.

Trabajo futuro, por orden de valor:

- StorageClass replicada y prueba de caída de nodo con PostgreSQL.
- `cert-manager` y TLS con un dominio de pruebas.
- `NetworkPolicy` para limitar el tráfico entre servicios.
- `kube-prometheus-stack` y Loki para métricas y logs.
- Copias de seguridad con un CronJob de `pg_dump` a un PVC o almacenamiento
  externo.
- `External Secrets` o SOPS para rotar credenciales sin `kubectl`.
- Pruebas automatizadas de las URLs dentro del clúster, además de las de CI.

## 11. Conclusiones

El proyecto empezó como un ejercicio de despliegue y terminó siendo una
práctica de **operación**: la parte difícil no fue escribir los manifiestos,
sino entender qué pasa cuando algo falla. Ver que un Pod se recrea solo es
sencillo; ver que el Ingress desaparece porque Traefik estaba en el nodo
equivocado, y arreglarlo con una decisión de arquitectura, es lo que de verdad
se aprende.

También cambió mi forma de trabajar: una rama por fase, un PR por cambio, una
release por hito y una pipeline que despliega en un clúster limpio hacen que el
repositorio se explique solo. Si algo funciona solo en mi máquina, la CI lo
descubre.

Competencias del ciclo que se ponen en juego:

| Competencia | Dónde se demuestra |
| --- | --- |
| Administración de sistemas operativos | WSL2, Docker, límites del sistema, `sysctl` |
| Servicios de red e internet | Ingress, DNS, servicios ClusterIP, balanceo |
| Implantación de aplicaciones web | nginx, ConfigMap, Adminer, PostgreSQL |
| Gestión de bases de datos | PVC, `pg_dump`, conexión por Service |
| Seguridad y alta disponibilidad | Secretos, gitleaks, sondas, caída de nodo |
| Automatización y CI/CD | GitHub Actions, k3d en limpio, validaciones |
| Documentación técnica | README, memoria, ADR, runbook y pruebas |

## 12. Bibliografía

Documentación consultada en diciembre de 2026:

- Kubernetes: <https://kubernetes.io/docs/concepts/>
- k3d: <https://k3d.io/>
- K3s: <https://docs.k3s.io/>
- Kustomize: <https://kubectl.docs.kubernetes.io/guides/introduction/kustomize/>
- Traefik: <https://doc.traefik.io/traefik/>
- PostgreSQL 16: <https://www.postgresql.org/docs/16/>
- Adminer: <https://www.adminer.org/>
- GitHub Actions: <https://docs.github.com/actions>
- gitleaks: <https://github.com/gitleaks/gitleaks>
- kubeconform: <https://github.com/yannh/kubeconform>
- yamllint: <https://yamllint.readthedocs.io/>
# ADR-002 · Organizar los manifiestos con Kustomize

- **Estado**: aceptada
- **Fecha**: 2026-12-14
- **Decisión relacionada**: `k8s/kustomization.yaml`, `Makefile`

## Contexto

El proyecto tiene cuatro aplicaciones (web, envíos, PostgreSQL y Adminer), un
namespace, un Ingress y un objeto de sistema (`HelmChartConfig` de Traefik).
Todos los objetos del namespace deben crearse en `mini-nortelog`, y el orden
importa: el Ingress no tiene sentido antes que los Services, y el
`HelmChartConfig` debe aplicarse antes de publicar cargas.

Los manifiestos tienen que ser fáciles de leer y de revisar en un Pull Request,
sin valores generados ni capas ocultas. El repositorio es académico y debe
poder entenderse abriendo los ficheros.

## Alternativas consideradas

| Alternativa | Por qué no |
| --- | --- |
| `kubectl apply -f k8s/` con todos los YAML sueltos | No fija el namespace de forma centralizada, no agrupa por aplicación y el orden depende de los nombres de fichero. |
| **Helm** con un chart por aplicación | Potente, pero añade plantillas, `values.yaml`, releases y estados que el proyecto no necesita. Además, el único chart real (Traefik) ya lo gestiona K3s. |
| **Terraform** u otra herramienta de infraestructura | Gestiona el ciclo de vida con estado y proveedores; es más de lo necesario para aplicar YAML a un clúster local. |
| **Argo CD / Flux** | Excelente para GitOps, pero exige un clúster permanente y una capa extra que no aporta a las pruebas de este trabajo. |
| **Kustomize** ✅ | Viene integrado en `kubectl`, no necesita instalar nada, permite fijar el namespace y agrupar recursos por carpeta sin plantillas. |

## Decisión

Usar **Kustomize** con esta estructura:

- un `kustomization.yaml` por aplicación (`web`, `envios`, `postgres`,
  `adminer`) que agrupa sus recursos;
- un `kustomization.yaml` raíz que fija `namespace: mini-nortelog` y reúne
  namespace, aplicaciones e Ingress;
- un `kustomization.yaml` aparte en `k8s/system/` para el objeto de
  `kube-system`.

La aplicación se hace en dos pasos:

```bash
kubectl apply -k k8s/system/
kubectl apply -k k8s/
```

## Consecuencias

### Ventajas

- **Cero herramientas extra**: `kubectl` ya incluye Kustomize.
- **Namespace centralizado**: no hay que repetir `-n mini-nortelog` ni confiar
  en el contexto actual.
- **Legible**: cada aplicación se revisa en su carpeta; el diff de un PR se
  entiende sin plantillas.
- **Orden explícito**: `system` antes que `k8s`; el resto lo resuelve la API.
- **Compatible con la pipeline**: `kubectl apply -k` es el mismo comando en
  local y en GitHub Actions.

### Limitaciones

- **Sin plantillas ni bucles**: si el proyecto creciera a varios entornos,
  habría que añadir *overlays* por entorno.
- **Sin gestión de releases**: no hay `helm list` ni historial de chart; el
  historial es el de Git y el de los `rollout` de Kubernetes.
- **El orden no es mágico**: Kustomize no espera a que un recurso esté listo
  antes de aplicar el siguiente; para eso están los `rollout status` del
  Makefile.

## Cuándo revisar esta decisión

Si aparecen varios entornos con diferencias reales (por ejemplo, réplicas y
recursos distintos en producción), se añadirán overlays de Kustomize. Si el
proyecto necesitara plantillas complejas o distribución como chart, se
replantearía Helm, pero no antes.
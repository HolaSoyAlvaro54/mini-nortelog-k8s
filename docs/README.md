# Documentación · mini-nortelog-k8s

Esta carpeta contiene la documentación completa del proyecto. El
[README de la raíz](../README.md) es la presentación rápida (qué es y cómo se
levanta en tres comandos); aquí está el detalle técnico y académico.

| Documento | Qué contiene | Cuándo leerlo |
| --- | --- | --- |
| [01-memoria.md](01-memoria.md) | Memoria del proyecto: contexto, objetivos, requisitos, planificación, resultados y conclusiones | Para evaluar el trabajo de principio a fin |
| [02-arquitectura.md](02-arquitectura.md) | Diseño técnico: componentes, red, almacenamiento, configuración, capacidad y convenciones | Para entender cómo encaja cada pieza |
| [03-despliegue.md](03-despliegue.md) | Guía de despliegue desde cero, pipeline de CI y comprobaciones | Para reproducirlo en otro equipo |
| [04-operacion.md](04-operacion.md) | Operación diaria, actualizaciones, diagnóstico y copias de seguridad | Para mantenerlo vivo |
| [pruebas.md](pruebas.md) | Las 7 pruebas con capturas reales de terminal | Para ver las evidencias |
| [adr/](adr/) | Decisiones de arquitectura razonadas (ADR-001 a ADR-005) | Para saber por qué se eligió cada opción |
| [RB-01](../runbooks/RB-01-despliegue-desde-cero.md) | Runbook de despliegue y diagnóstico rápido | Cuando algo falla y hay prisa |

## Por dónde empezar

- **Evaluación del proyecto:** [01-memoria.md](01-memoria.md) →
  [pruebas.md](pruebas.md) → [02-arquitectura.md](02-arquitectura.md).
- **Ponerlo en marcha:** [03-despliegue.md](03-despliegue.md); si algo falla,
  [RB-01](../runbooks/RB-01-despliegue-desde-cero.md).
- **Mantenimiento:** [04-operacion.md](04-operacion.md) y los [ADR](adr/).

## Estado

| Dato | Valor |
| --- | --- |
| Versión documentada | v1.0.0 (14 de diciembre de 2026) |
| Última release | [v1.0.0 · NorteLog en Kubernetes](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/releases/tag/v1.0.0) |
| Pipeline | [CI en verde](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/actions/workflows/ci.yml) |
| Pruebas | 7 de 7 documentadas con capturas |
| Autor | Álvaro González Jabón · 2.º ASIR |

## Convenciones

- Los comandos se ejecutan **desde la raíz del repositorio**, salvo que se
  indique otra cosa.
- `mini-nortelog` es a la vez el nombre del clúster de k3d y el del namespace
  de Kubernetes.
- Las URLs usan el puerto **8080** del host y dominios `*.localhost`, que
  resuelven a `127.0.0.1` sin tocar `/etc/hosts`.
- Las versiones de las herramientas y de las imágenes están fijadas y se
  indican en cada documento.
- «Pod», «Service», «Deployment» y «PVC» se escriben con mayúscula cuando se
  refieren al objeto de Kubernetes.

## Índice de decisiones

| ADR | Decisión |
| --- | --- |
| [001](adr/001-k3d.md) | Usar k3d como clúster de Kubernetes local |
| [002](adr/002-kustomize.md) | Organizar los manifiestos con Kustomize |
| [003](adr/003-secretos-fuera-de-git.md) | Crear el Secret fuera de Git a partir de `.env` |
| [004](adr/004-traefik-fijado-al-server.md) | Fijar Traefik al nodo `server-0` |
| [005](adr/005-local-path.md) | Usar la StorageClass `local-path` de K3s |
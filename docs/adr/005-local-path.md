# ADR-005 · Usar la StorageClass `local-path` de K3s

- **Estado**: aceptada
- **Fecha**: 2026-12-14
- **Decisión relacionada**: `k8s/postgres/pvc.yaml`,
  `k8s/postgres/deployment.yaml`, `docs/pruebas.md` (prueba 6)

## Contexto

PostgreSQL necesita un volumen que sobreviva al Pod. El clúster es local, con
tres nodos que son contenedores Docker, no hay proveedor de nube ni un servidor
NFS, y el proyecto debe poder levantarse en cualquier portátil sin instalar un
sistema de almacenamiento distribuido.

## Alternativas consideradas

| Alternativa | Por qué no |
| --- | --- |
| `emptyDir` | Se borra con el Pod; no sirve para una base de datos. |
| `hostPath` escrito a mano | Ata el Pod a un nodo concreto y hay que crear el directorio; menos portable y más fácil de romper. |
| **NFS** | Necesita un servidor NFS adicional, configuración y red; demasiado para un laboratorio de un solo equipo. |
| **Longhorn** | Excelente para HA, pero consume varios GB de RAM y discos por nodo; no cabe en el presupuesto de 2 GB. |
| **Ceph / Rook** | Mucho más pesado y complejo; pensado para clústeres grandes. |
| **CSI de nube (EBS, etc.)** | No aplica a un clúster local sin nube. |
| **`local-path`** ✅ | Viene con K3s, no hay que instalar nada y aprovisiona volúmenes automáticamente. |

## Decisión

Usar la StorageClass **`local-path`** que incluye K3s, con un PVC de **1 GiB**,
modo `ReadWriteOnce`:

```yaml
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: local-path
  resources:
    requests:
      storage: 1Gi
```

PostgreSQL monta el PVC en `/var/lib/postgresql/data` y usa
`PGDATA=/var/lib/postgresql/data/pgdata`. La estrategia del Deployment es
**`Recreate`** porque el volumen no puede montarse en dos Pods a la vez.

## Consecuencias

### Ventajas

- **Cero instalación**: K3s ya trae la StorageClass y el provisioner.
- **Aprovisionamiento automático**: el PV se crea al aplicar el PVC.
- **Persistencia real entre Pods y entre `stop`/`start`** (prueba 6a y 6b).
- **Suficiente para el objetivo**: demostrar la diferencia entre el ciclo de
  vida del Pod y el del volumen.

### Limitaciones

- **El PV queda atado a un nodo** mediante `nodeAffinity`. Si ese nodo cae, el
  Pod no puede montarse en otro y se queda `Pending` hasta que vuelva.
- **No hay réplicas**: el volumen vive en el sistema de ficheros del
  contenedor del nodo.
- **`make destroy` borra los datos**: al eliminar los contenedores se pierde el
  directorio del PV.
- **No hay copias automáticas**: la copia lógica con `pg_dump` es manual
  ([04-operacion.md](../04-operacion.md#7-copias-de-seguridad)).

## Cuándo revisar esta decisión

Si el requisito pasa a ser que los datos sobrevivan a la pérdida de un nodo,
habrá que migrar a una StorageClass replicada (Longhorn, Ceph) o a un servicio
gestionado, y añadir un ADR que sustituya a este. La prueba 5 y la prueba 6
dejan claro el motivo.
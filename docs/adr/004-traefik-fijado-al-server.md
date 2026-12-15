# ADR-004 · Fijar Traefik al nodo `server-0`

- **Estado**: aceptada
- **Fecha**: 2026-12-14
- **Decisión relacionada**: `k8s/system/traefik-helmchartconfig.yaml`,
  `docs/pruebas.md` (prueba 5)

## Contexto

K3s instala Traefik como controlador de Ingress mediante un HelmChart en
`kube-system`. Por defecto, su Deployment puede colocarse en cualquier nodo del
clúster. En la prueba de caída de un nodo se detuvo `agent-1` y las **tres
URLs dejaron de responder** con código `000`: Traefik estaba en ese agente.

La web y Envíos tenían Pods en otros nodos, así que el problema no era la
aplicación: era el punto de entrada. Un Ingress controller que puede caer con
cualquier worker convierte la caída de un nodo en una caída total del servicio.

## Alternativas consideradas

| Alternativa | Por qué no |
| --- | --- |
| Dejarlo como está | La caída de un agente tumba las tres URLs; inaceptable para la prueba 5. |
| Ejecutar Traefik como DaemonSet en los tres nodos | Añade tres instancias, más consumo y complejidad; el loadbalancer de k3d tendría que repartir entre todas. |
| Dos réplicas con `podAntiAffinity` | Mejora la disponibilidad, pero sigue habiendo dos Pods que mantener y actualizar; para un laboratorio es más de lo necesario. |
| Un balanceador externo | No existe en local y añade una pieza fuera del clúster. |
| **Fijarlo al control-plane con `nodeSelector`** ✅ | Una sola instancia, en el nodo que ya es imprescindible para la API. |

## Decisión

Añadir un `HelmChartConfig` en `kube-system` que configure el chart de Traefik
con:

```yaml
spec:
  valuesContent: |-
    nodeSelector:
      node-role.kubernetes.io/control-plane: "true"
```

Se aplica con `kubectl apply -k k8s/system/` antes que el resto (`make deploy`
lo hace en ese orden).

## Consecuencias

### Ventajas

- **El Ingress sobrevive a la caída de un agente**: la prueba 5 lo confirma;
  web y Envíos siguen respondiendo.
- **Una sola instancia** que mantener y actualizar.
- **Coherencia con la topología**: el control-plane ya es un punto único para
  la API; no se añade un nuevo tipo de dependencia, se concentra en el nodo que
  ya era crítico.
- **Configuración declarativa y versionada**, compatible con las
  actualizaciones de K3s (el `HelmChartConfig` se mantiene).

### Limitaciones

- **Si cae `server-0`, se cae todo**: API, scheduler y ahora también el
  Ingress. Es la consecuencia de tener un solo servidor, ya documentada en el
  [ADR-001](001-k3d.md). En producción habría varios servidores y Traefik con
  réplicas.
- **Traefik compite por recursos con el control-plane**; con los límites
  actuales es suficiente, pero se vigila en un clúster más cargado.
- **Depende de la etiqueta del rol**: si k3d cambiara la etiqueta
  `node-role.kubernetes.io/control-plane`, el `nodeSelector` dejaría de
  seleccionar el nodo y el Pod quedaría `Pending`. Se comprobaría con
  `kubectl get nodes --show-labels`.

## Cuándo revisar esta decisión

Si el clúster pasa a tener varios servidores o se migra a un entorno gestionado,
Traefik debería tener varias réplicas con antiafinidad entre nodos (o usar el
balanceador del proveedor) y este ADR quedaría sustituido.
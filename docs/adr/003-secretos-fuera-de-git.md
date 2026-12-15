# ADR-003 · Crear el Secret fuera de Git a partir de `.env`

- **Estado**: aceptada
- **Fecha**: 2026-12-14
- **Decisión relacionada**: `.env.example`, `Makefile` (`secret`),
  `k8s/postgres/deployment.yaml`, `.github/workflows/ci.yml`

## Contexto

PostgreSQL necesita un usuario, una contraseña y un nombre de base de datos. El
repositorio es **público** y se publica como trabajo de clase, así que ninguna
credencial real puede estar en Git, ni siquiera en un commit antiguo.

A la vez, el despliegue tiene que ser sencillo para quien clone el proyecto: no
se puede pedir que instale un gestor de secretos ni que configure un proveedor
de nube para probar una práctica local.

## Alternativas consideradas

| Alternativa | Por qué no |
| --- | --- |
| Escribir el Secret en `k8s/` con valores en base64 | Base64 no es cifrado: la contraseña quedaría publicada. |
| Commitear un `Secret` con datos de ejemplo y editarlo a mano | Se olvida, se mezcla con datos reales y gitleaks lo detecta. |
| **SOPS + age** | Cifra los secretos en Git y es una buena opción de equipo, pero exige gestionar claves y añadir herramientas al flujo. |
| **Sealed Secrets** | Necesita un controlador en el clúster y un binario para sellar; más piezas de las necesarias. |
| **External Secrets / Vault** | Pensados para producción y nubes; sobredimensionados para un k3d local. |
| **`.env` + `kubectl create secret`** ✅ | Sencillo, sin dependencias, con el secreto solo en el clúster y en el fichero ignorado. |

## Decisión

- El repo contiene **`.env.example`** con valores de mentira y comentarios.
- Cada persona copia el fichero a `.env` y cambia la contraseña.
- `.env` está en `.gitignore`; gitleaks revisa todo el historial en cada
  ejecución de la pipeline.
- `make secret` lee el `.env`, comprueba que las tres variables tienen valor y
  crea o actualiza el Secret `postgres-credentials` con
  `kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`.
- El Deployment de PostgreSQL consume el Secret con `envFrom.secretRef`; el
  manifiesto no contiene credenciales.
- En CI se ejecuta `make secret ENV_FILE=.env.example`: el clúster de pruebas
  usa las credenciales de ejemplo, que no sirven para nada fuera de él.

## Consecuencias

### Ventajas

- **Nada sensible en Git**, ni en el historial.
- **Un solo origen** para las credenciales locales (`.env`).
- **Sin herramientas extra**: `kubectl` y `make` bastan.
- **La pipeline demuestra el flujo completo**, incluida la creación del
  Secret, en un clúster limpio.

### Limitaciones

- **Hay que ejecutar `make secret`** después de `make destroy` o en un clon
  nuevo; el README y el runbook lo repiten.
- **No hay historial ni auditoría** de cambios de credenciales: el Secret vive
  solo en el clúster.
- **La rotación es manual** y requiere cambiar la contraseña dentro de
  PostgreSQL, no solo el Secret (ver
  [04-operacion.md](../04-operacion.md#52-credenciales-de-postgresql)).
- **No hay cifrado adicional configurado** para los Secret de etcd; en un
  entorno real se activaría cifrado en reposo y un gestor dedicado.

## Cuándo revisar esta decisión

Si el proyecto pasa a tener varios entornos, varias personas o requisitos de
auditoría, se migrará a SOPS + age o a Sealed Secrets, manteniendo el mismo
contrato: el manifiesto referencia un Secret y el secreto nunca se escribe en
claro en Git.
#!/usr/bin/env bash
# Comprueba buenas prácticas mínimas en los manifiestos de k8s/:
#   - todo objeto lleva las etiquetas app y part-of: mini-nortelog
#   - ninguna imagen usa latest y todas llevan etiqueta
# Uso: ./scripts/check-labels.sh   (lo ejecuta también la pipeline)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail=0

while IFS= read -r file; do
  # Los kustomization.yaml no describen objetos del clúster.
  [[ "$(basename "$file")" == "kustomization.yaml" ]] && continue

  if ! grep -q 'part-of: mini-nortelog' "$file"; then
    echo "FALLO: $file no lleva la etiqueta part-of: mini-nortelog"
    fail=1
  fi
  if ! grep -qE '^[[:space:]]+app: ' "$file"; then
    echo "FALLO: $file no lleva la etiqueta app"
    fail=1
  fi
  while IFS= read -r line; do
    image="$(echo "$line" | sed -E 's/^[[:space:]]*image:[[:space:]]*//' | tr -d '"')"
    if [[ "$image" != *:* || "$image" == *:latest ]]; then
      echo "FALLO: $file usa una imagen sin versión fija: $image"
      fail=1
    fi
  done < <(grep -E '^[[:space:]]*image:' "$file" || true)
done < <(find "$root/k8s" -type f -name '*.yaml' | sort)

if [[ $fail -eq 0 ]]; then
  echo "OK: etiquetas app/part-of e imágenes con versión fija en todos los manifiestos."
fi
exit $fail
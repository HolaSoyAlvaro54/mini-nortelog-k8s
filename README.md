# mini-nortelog-k8s

Versión reducida de los servicios de NorteLog (web corporativa, seguimiento de
envíos, PostgreSQL y Adminer) desplegada en un clúster local de Kubernetes
creado con k3d.

```bash
cp .env.example .env
make cluster secret deploy test
```

[![CI](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/actions/workflows/ci.yml/badge.svg)](https://github.com/HolaSoyAlvaro54/mini-nortelog-k8s/actions/workflows/ci.yml)

La pipeline valida los manifiestos y despliega el proyecto en un clúster k3d
limpio en cada push y en cada Pull Request.

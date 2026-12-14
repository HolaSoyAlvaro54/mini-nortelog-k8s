# mini-nortelog-k8s

Versión reducida de los servicios de NorteLog (web corporativa, seguimiento de
envíos, PostgreSQL y Adminer) desplegada en un clúster local de Kubernetes
creado con k3d.

```bash
cp .env.example .env
make cluster secret deploy test
```

La documentación completa está en preparación.

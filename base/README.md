# Kustomize version, for learning

For anything beyond a test bench, use the [Helm chart](../README.md). This folder contains a **homelab / test deployment** of **ChirpStack v4** on Kubernetes using **k3s** and **Kustomize**.

> ⚠️ **Not for production use**
>
> This setup is intentionally minimal and designed for learning and experimentation.
> It does **not** implement production-grade guarantees such as high availability,
> secure secret management, backups, strict startup ordering, or network isolation.

---

## Scope and intent

This project is intended to:

- learn and understand ChirpStack v4 internals
- experiment with LoRaWAN data flow on Kubernetes
- explore Kubernetes networking (NodePort, ClusterIP)
- understand StatefulSets and local storage behavior
- build a reproducible homelab setup

It is **not intended** for:

- production deployments
- internet-facing services
- commercial or critical infrastructure use

---

## Deployed components

The following components are deployed:

- **ChirpStack v4**
- **ChirpStack Gateway Bridge**
- **ChirpStack REST API**
- **Mosquitto** (MQTT broker)
- **PostgreSQL**
- **Redis**

All container images used are **multi-architecture** and can run on mixed-architecture clusters.

---

## Architecture

![Architecture LoRaWAN + ChirpStack](../docs/chirpstack-v4-kubernetes.svg)

---

## Deployment

### Requirements

- Kubernetes cluster (tested with **k3s**)
- `kubectl` and `kustomize`
- A LoRa gateway configured to forward packets using UDP/1700, or
- The ChirpStack Simulator: https://github.com/brocaar/chirpstack-simulator

### Apply manifests (recommended order)

Kubernetes is declarative and asynchronous, and **does not guarantee startup order**.  
For a predictable first deployment in a homelab, it is recommended to apply the manifests in the following order:

```bash
kubectl apply -k base/mosquitto
kubectl apply -k base/chirpstack-gateway-bridge
kubectl apply -k base/postgres
kubectl apply -k base/redis
kubectl apply -k base/chirpstack
kubectl apply -k base/chirpstack-api
```

This order reflects the runtime dependencies between components and reduces initial connection errors during first startup.

## Startup orchestration (intentional choice)

This repository intentionally does **not** implement startup orchestration mechanisms such as:

- initContainers
- explicit dependency checks
- cross-component readiness gating

Kubernetes remains fully declarative and asynchronous in this setup.

The goal is to keep the deployment simple and transparent for learning purposes, and to avoid hiding behavior behind orchestration logic. All components are expected to handle delayed dependencies gracefully and to retry connections until required services become available.

This approach favors clarity and debuggability over strict startup guarantees, which are typically required only in production-grade environments.

## Storage

This setup relies on the default k3s StorageClass:

- StorageClass: `local-path` (default)
- Provisioner: `rancher.io/local-path`
- VolumeBindingMode: `WaitForFirstConsumer`
- ReclaimPolicy: `Delete`

### Implications

- Volumes are **node-local**
- PostgreSQL and Redis data are stored on the **node where the pod is scheduled**
- There is no replication and no failover
- Deleting a PVC permanently deletes the underlying data

A multi-node cluster does **not** imply multi-node storage.

This behavior is intentional and acceptable for a homelab environment.

## Secrets and security

Security is intentionally minimal in this repository.

- Credentials are stored in plain text
- Kubernetes `Secret` objects are not used
- No encryption at rest
- No NetworkPolicies
- No additional RBAC hardening

This setup is suitable only for isolated test or homelab environments and must not be exposed to the public Internet or used with sensitive data.

## Network exposure

The following services are exposed using NodePort:

- ChirpStack UI: NodePort 30080 (HTTP), first login `admin` / `admin`: change it
- ChirpStack API: NodePort 30090 (HTTP)
- ChirpStack Gateway Bridge: NodePort 30070 (UDP)

No TLS, authentication layer, or IP filtering is enforced.

## Pod placement

No explicit scheduling constraints (nodeSelector or affinity) are defined.

Kubernetes decides pod placement dynamically. Stateful workloads become implicitly bound to a node due to node-local storage.

Pinning PostgreSQL and Redis to a specific node is recommended for stability, but is not implemented in this repository.

## Known limitations

- PostgreSQL 14 no longer gets fixes since November 2026. It stays here because a newer
  major version cannot open existing volumes; the Helm chart uses PostgreSQL 17
- No high availability
- No backups
- Plain-text credentials
- No monitoring or alerting
- No strict startup ordering enforced by Kubernetes
- Deleting resources may irreversibly delete data due to local storage

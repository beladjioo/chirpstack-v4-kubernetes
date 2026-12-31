# ChirpStack v4 on Kubernetes

[![CI](https://github.com/beladjioo/chirpstack-v4-kubernetes/actions/workflows/ci.yml/badge.svg)](https://github.com/beladjioo/chirpstack-v4-kubernetes/actions/workflows/ci.yml)

A Helm chart that runs a complete LoRaWAN network server: ChirpStack v4, its gateway
bridge and REST API, with Mosquitto, PostgreSQL and Redis. It runs on amd64 and arm64.

```mermaid
flowchart LR
  S[Sensors] -. LoRa EU868 .-> G[Gateways]
  G -- Semtech UDP --> B[Gateway bridge]
  B <-- MQTT --> M[Mosquitto]
  M <-- MQTT --> C[ChirpStack]
  C --- P[(PostgreSQL)]
  C --- R[(Redis)]
  A[REST API] -- gRPC --> C
  M -- events --> Y[Your applications]
```

## Install

```bash
git clone https://github.com/beladjioo/chirpstack-v4-kubernetes
cd chirpstack-v4-kubernetes
helm install lns charts/chirpstack -n chirpstack --create-namespace --wait
```

Helm then prints how to open the web UI and read the generated admin password. Point your
gateways (Semtech UDP packet forwarder) to port 30070 of any node.

## What the chart takes care of

- **Passwords.** Generated at install, kept across upgrades, stored in one Secret. ChirpStack's
  default `admin/admin` is replaced before `helm install` returns.
- **MQTT access.** No anonymous access. The bridge sees gateway topics only, and your
  applications get a read-only `integration` user limited to `application/#`.
- **Network.** Only the pods that need PostgreSQL, Redis and MQTT can reach them.
- **Pods.** Non-root, read-only file system, no Linux capability, memory limits, health checks.
- **Pinned versions.** No floating image tag.

## Settings

Everything is in [`values.yaml`](charts/chirpstack/values.yaml), with comments. The main ones:

| To | Set |
|---|---|
| Use your own Secret (needed with Argo CD) | `existingSecret` |
| Use an external PostgreSQL, Redis or MQTT broker | `postgresql.enabled=false`, `postgresql.host=...` (same for `redis`, `mosquitto`) |
| Publish the web UI | `ingress.enabled`, `ingress.host`, `ingress.tlsSecret` |
| Give gateways a load balancer address | `gatewayBridge.service.type=LoadBalancer` |
| Use another region | `enabledRegions`, `extraRegions`, `gatewayBridge.region` |

## Before you rely on it

The defaults suit a test bench or a small network. For a service people depend on, you still need:

- **Backups.** The chart makes none. ChirpStack keeps devices, keys and sessions in PostgreSQL:
  back it up, together with the Secret, and test the restore.
- **Database failover.** PostgreSQL, Redis and Mosquitto run as single pods. Use external
  services if you need them to survive the loss of a node.
- **A protected gateway link.** Semtech UDP has no encryption or authentication. Keep it on a
  private network or a VPN.
- **TLS** on the web UI, through the ingress.

Only EU868 ships with the chart, and only one ChirpStack replica is tested.

## Tests

On every change, CI installs the chart on a real cluster (kind) and runs
[`tests/e2e.py`](tests/e2e.py). The script plays a gateway and a sensor: it sends an encrypted
LoRaWAN frame over UDP and checks that ChirpStack decodes it. CI also checks that:

- the decoded value comes out on MQTT;
- a pod without the right label cannot reach the broker;
- passwords and data survive an upgrade and the loss of the PostgreSQL pod.

## Learning version

[`base/`](base/README.md) holds a minimal Kustomize version, without passwords or hardening. It is
easier to read if you want to understand how the pieces fit together.

## License

[MIT](LICENSE)

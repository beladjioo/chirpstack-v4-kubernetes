#!/usr/bin/env bash
# Runs e2e.py against the current cluster. Usage: tests/ci.sh helm|kustomize
set -euo pipefail
cd "$(dirname "$0")"
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT

node=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
export UDP_ADDR="$node:30070" REST_URL=http://127.0.0.1:18090 PAYLOAD="uplink-$RANDOM"
if [ "$1" = helm ]; then server=lns-chirpstack rest=lns-chirpstack-rest-api; else server=chirpstack rest=chirpstack-api-ui; fi

# The first start restarts ChirpStack until PostgreSQL is up.
for _ in $(seq 30); do
  token=$(kubectl exec "deploy/$server" -- chirpstack -c /etc/chirpstack create-api-key --name ci 2>/dev/null | sed -n 's/^token: //p') || true
  [ -n "$token" ] && break
  sleep 2
done
export API_TOKEN="${API_TOKEN:-$token}"

kubectl port-forward "svc/$rest" 18090:8090 >/dev/null &
if [ "$1" = kustomize ]; then
  sleep 3
  python3 e2e.py
  exit
fi

kubectl port-forward "svc/$server" 18080:8080 >/dev/null &
export UI_URL=http://127.0.0.1:18080
ADMIN_PASSWORD=$(kubectl get secret "$server" -o jsonpath='{.data.admin-password}' | base64 -d)
export ADMIN_PASSWORD
mqtt_password=$(kubectl get secret "$server" -o jsonpath='{.data.mqtt-integration-password}' | base64 -d)

# subscriber <pod> <labels>: waits for one decoded uplink
subscriber() {
  kubectl delete pod "$1" --ignore-not-found --wait >/dev/null
  kubectl run "$1" --image eclipse-mosquitto:2.0.23 --restart Never --labels "$2" --command -- \
    mosquitto_sub -h "$server-mosquitto" -u integration -P "$mqtt_password" -t 'application/+/device/+/event/up' -C 1 -W 60 >/dev/null
}
subscriber allowed "$server-mqtt-client=true"
subscriber blocked "app=other"
kubectl wait pod/allowed --for condition=Ready --timeout 60s >/dev/null
sleep 3

python3 e2e.py

kubectl wait pod/allowed --for jsonpath='{.status.phase}'=Succeeded --timeout 60s >/dev/null
data=$(kubectl logs allowed | python3 -c 'import base64, json, sys; print(base64.b64decode(json.load(sys.stdin)["data"]).decode())')
[ "$data" = "$PAYLOAD" ] || { echo "MQTT gave '$data' instead of '$PAYLOAD'"; exit 1; }
echo "ok  the decoded value came out on MQTT"

if kubectl logs blocked 2>/dev/null | grep -q '"data"'; then echo "a pod without the label read the sensor data"; exit 1; fi
echo "ok  a pod without the label got nothing"

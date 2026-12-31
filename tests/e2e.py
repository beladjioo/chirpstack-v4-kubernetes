#!/usr/bin/env python3
"""Send one real LoRaWAN uplink through the whole chain and check it arrives.

Plays a gateway (Semtech UDP) and an ABP device (LoRaWAN 1.0.3, EU868):
UDP -> gateway bridge -> MQTT -> ChirpStack -> PostgreSQL, read back over REST.
Needs Python 3 and openssl 3, nothing else.

  REST_URL=http://localhost:8090 UDP_ADDR=localhost:1700 API_TOKEN=... tests/e2e.py

Add UI_URL and ADMIN_PASSWORD to also check that admin/admin is refused.
"""
import base64
import json
import os
import secrets
import socket
import struct
import subprocess
import time
import urllib.error
import urllib.request

REST = os.environ["REST_URL"].rstrip("/")
HOST, PORT = os.environ["UDP_ADDR"].rsplit(":", 1)
TOKEN = os.environ["API_TOKEN"]
PAYLOAD = os.environ.get("PAYLOAD", "hello").encode()


def api(method, path, body=None, token=TOKEN):
    req = urllib.request.Request(REST + path, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Grpc-Metadata-Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=10) as res:
            return json.load(res)
    except urllib.error.HTTPError as err:
        raise RuntimeError(f"{method} {path}: HTTP {err.code} {err.read().decode()}") from None


def can_sign_in(password):
    """Sign in to the web UI as admin, with the gRPC-Web call the UI makes."""
    fields = b"".join(bytes([tag, len(v)]) + v for tag, v in ((0x0A, b"admin"), (0x12, password.encode())))
    req = urllib.request.Request(os.environ["UI_URL"].rstrip("/") + "/api.InternalService/Login", method="POST",
                                 data=b"\x00" + struct.pack(">I", len(fields)) + fields)
    req.add_header("Content-Type", "application/grpc-web+proto")
    with urllib.request.urlopen(req, timeout=10) as res:
        status, body = res.headers.get("grpc-status"), res.read()
    return status in (None, "0") and b"grpc-status:0" in body.replace(b" ", b"")


def openssl(*args, data):
    return subprocess.run(["openssl", *args], input=data, capture_output=True, check=True).stdout


def uplink(dev_addr, nwk_key, app_key, fcnt, port, payload):
    """PHYPayload of an unconfirmed uplink: encrypted payload, then MIC."""
    addr, counter = dev_addr[::-1], struct.pack("<I", fcnt)
    blocks = b"".join(b"\x01" + bytes(5) + addr + counter + bytes([0, i + 1]) for i in range((len(payload) + 15) // 16))
    stream = openssl("enc", "-aes-128-ecb", "-nopad", "-K", app_key.hex(), data=blocks)
    frame = b"\x40" + addr + b"\x00" + counter[:2] + bytes([port]) + bytes(a ^ b for a, b in zip(payload, stream))
    b0 = b"\x49" + bytes(5) + addr + counter + bytes([0, len(frame)])
    mic = openssl("mac", "-binary", "-cipher", "AES-128-CBC", "-macopt", f"hexkey:{nwk_key.hex()}", "CMAC", data=b0 + frame)
    return frame + mic[:4]


def send(gateway, frame):
    """PUSH_DATA with one received packet. The bridge must acknowledge it."""
    rx = {"tmst": int(time.time() * 1e6) % 2**32, "freq": 868.1, "chan": 0, "rfch": 0, "stat": 1, "modu": "LORA",
          "datr": "SF7BW125", "codr": "4/5", "rssi": -50, "lsnr": 8.0, "size": len(frame),
          "data": base64.b64encode(frame).decode()}
    token = secrets.token_bytes(2)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(5)
        sock.sendto(b"\x02" + token + b"\x00" + gateway + json.dumps({"rxpk": [rx]}).encode(), (HOST, int(PORT)))
        assert sock.recv(64) == b"\x02" + token + b"\x01", "no PUSH_ACK from the gateway bridge"


def main():
    try:
        api("GET", "/api/tenants?limit=1", token=None)
    except RuntimeError as err:
        assert "401" in str(err), err
    else:
        raise AssertionError("the REST API answered without a token")
    print("ok  the REST API refuses a request without a token")

    if os.environ.get("UI_URL"):
        assert can_sign_in(os.environ["ADMIN_PASSWORD"]), "the generated admin password does not work"
        assert not can_sign_in("admin"), "admin/admin still works"
        print("ok  the generated admin password works, admin/admin is refused")

    gateway, dev_eui, dev_addr = secrets.token_bytes(8), secrets.token_bytes(8), b"\x01" + secrets.token_bytes(3)
    nwk_key, app_key = secrets.token_bytes(16), secrets.token_bytes(16)
    device = f"/api/devices/{dev_eui.hex()}"
    tenant = api("POST", "/api/tenants", {"tenant": {"name": "e2e", "canHaveGateways": True}})["id"]
    try:
        api("POST", "/api/gateways", {"gateway": {
            "gatewayId": gateway.hex(), "name": "e2e", "tenantId": tenant, "statsInterval": 30}})
        profile = api("POST", "/api/device-profiles", {"deviceProfile": {
            "name": "e2e", "tenantId": tenant, "region": "EU868", "macVersion": "LORAWAN_1_0_3",
            "regParamsRevision": "A", "adrAlgorithmId": "default", "uplinkInterval": 3600}})["id"]
        app = api("POST", "/api/applications", {"application": {"name": "e2e", "tenantId": tenant}})["id"]
        api("POST", "/api/devices", {"device": {
            "devEui": dev_eui.hex(), "name": "e2e", "applicationId": app, "deviceProfileId": profile}})
        api("POST", f"{device}/activate", {"deviceActivation": {
            "devAddr": dev_addr.hex(), "appSKey": app_key.hex(), "nwkSEncKey": nwk_key.hex(),
            "sNwkSIntKey": nwk_key.hex(), "fNwkSIntKey": nwk_key.hex()}})
        print("ok  tenant, gateway, application and device created")

        assert not api("GET", device).get("lastSeenAt"), "a new device was already seen"
        send(gateway, uplink(dev_addr, nwk_key, app_key, 1, 1, PAYLOAD))
        print("ok  the gateway bridge acknowledged the frame")

        deadline = time.time() + 20
        while not api("GET", device).get("lastSeenAt"):
            assert time.time() < deadline, "ChirpStack never saw the uplink"
            time.sleep(1)
        print("ok  ChirpStack decoded the uplink and stored it")
    finally:
        api("DELETE", f"/api/tenants/{tenant}")


if __name__ == "__main__":
    main()

#!/usr/bin/env bash
# One-time setup for the HandsFree Chef kitchen simulator.
#
# Creates, under simulator/runtime/ (never committed):
#   certs/          a private certificate authority (CA) and a TLS certificate for the broker
#   passwd          broker accounts: hfc-app (the iPhone app) and hfc-devices (the simulated devices)
#   acl             what each account may read and write
#   mosquitto.conf  broker configuration: TLS on port 8883, no anonymous access
#   credentials.json  the generated passwords
# and copies the CA certificate into the app (recipe-gesture/Resources/mqtt-ca.pem), so the app
# trusts only this broker (certificate pinning).
#
# Usage: ./setup.sh            keep existing certificates and passwords
#        ./setup.sh --force    create new ones (rebuild the app afterwards)
set -euo pipefail

cd "$(dirname "$0")"
SIM_DIR="$(pwd)"
RUNTIME="$SIM_DIR/runtime"
CERTS="$RUNTIME/certs"
APP_CA="$SIM_DIR/../recipe-gesture/Resources/mqtt-ca.pem"
FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

fail() { echo "error: $*" >&2; exit 1; }

# --- Requirements -----------------------------------------------------------------------------
command -v mosquitto_passwd >/dev/null || fail "Mosquitto is not installed. Run: brew install mosquitto"
command -v python3 >/dev/null || fail "python3 not found"
command -v openssl >/dev/null || fail "openssl not found"

# --- Python environment for the simulated devices ---------------------------------------------
if [[ ! -x "$SIM_DIR/.venv/bin/python" ]]; then
  echo "• Creating Python environment (simulator/.venv)"
  python3 -m venv "$SIM_DIR/.venv"
fi
"$SIM_DIR/.venv/bin/pip" install --quiet --disable-pip-version-check -r "$SIM_DIR/requirements.txt"

mkdir -p "$CERTS"
chmod 700 "$RUNTIME"

# --- Certificates ------------------------------------------------------------------------------
if [[ $FORCE == 1 || ! -f "$CERTS/ca.crt" || ! -f "$CERTS/server.crt" ]]; then
  echo "• Creating certificate authority and broker certificate"
  cat > "$CERTS/ca.cnf" <<'EOF'
[req]
distinguished_name = dn
prompt = no
[dn]
CN = HandsFree Chef Kitchen CA
[v3_ca]
basicConstraints = critical, CA:true
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
EOF
  cat > "$CERTS/server.cnf" <<'EOF'
[req]
distinguished_name = dn
prompt = no
[dn]
CN = hfc-broker
[server]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:hfc-broker, DNS:localhost, IP:127.0.0.1
EOF
  openssl genrsa -out "$CERTS/ca.key" 2048 2>/dev/null
  openssl req -x509 -new -sha256 -days 365 -key "$CERTS/ca.key" \
    -config "$CERTS/ca.cnf" -extensions v3_ca -out "$CERTS/ca.crt"
  openssl genrsa -out "$CERTS/server.key" 2048 2>/dev/null
  openssl req -new -sha256 -key "$CERTS/server.key" -config "$CERTS/server.cnf" -out "$CERTS/server.csr"
  # Apple accepts at most 825 days for TLS certificates; 365 keeps well inside that.
  openssl x509 -req -sha256 -days 365 -in "$CERTS/server.csr" \
    -CA "$CERTS/ca.crt" -CAkey "$CERTS/ca.key" -CAcreateserial \
    -extfile "$CERTS/server.cnf" -extensions server -out "$CERTS/server.crt" 2>/dev/null
  chmod 600 "$CERTS"/*.key
  rm -f "$CERTS/server.csr"
fi

# --- Accounts -----------------------------------------------------------------------------------
make_password() {
  # Easy to type on a phone: kitchen-xxxx-xxxx-xxxx (no look-alike characters).
  python3 -c 'import secrets; a="abcdefghjkmnpqrstuvwxyz23456789"; print("kitchen-" + "-".join("".join(secrets.choice(a) for _ in range(4)) for _ in range(3)))'
}
CREDENTIALS="$RUNTIME/credentials.json"
if [[ $FORCE == 1 || ! -f "$CREDENTIALS" ]]; then
  echo "• Creating broker accounts"
  APP_PASSWORD="$(make_password)"
  DEVICE_PASSWORD="$(make_password)"
  cat > "$CREDENTIALS" <<EOF
{"app_username": "hfc-app", "app_password": "$APP_PASSWORD",
 "device_username": "hfc-devices", "device_password": "$DEVICE_PASSWORD"}
EOF
  chmod 600 "$CREDENTIALS"
fi
APP_PASSWORD="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["app_password"])' "$CREDENTIALS")"
DEVICE_PASSWORD="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["device_password"])' "$CREDENTIALS")"

rm -f "$RUNTIME/passwd"
touch "$RUNTIME/passwd"
chmod 600 "$RUNTIME/passwd"
mosquitto_passwd -b "$RUNTIME/passwd" hfc-app "$APP_PASSWORD"
mosquitto_passwd -b "$RUNTIME/passwd" hfc-devices "$DEVICE_PASSWORD"

# Least privilege: the app can only send commands and read device data; devices the opposite.
cat > "$RUNTIME/acl" <<'EOF'
user hfc-app
topic write hfc/kitchen/+/set
topic read hfc/kitchen/+/config
topic read hfc/kitchen/+/state
topic read hfc/kitchen/+/availability

user hfc-devices
topic read hfc/kitchen/+/set
topic write hfc/kitchen/+/config
topic write hfc/kitchen/+/state
topic write hfc/kitchen/+/availability
EOF
chmod 600 "$RUNTIME/acl"

# --- Broker configuration ----------------------------------------------------------------------
cat > "$RUNTIME/mosquitto.conf" <<EOF
# Generated by simulator/setup.sh
allow_anonymous false
password_file $RUNTIME/passwd
acl_file $RUNTIME/acl
persistence false
connection_messages true
log_dest stdout
log_type error
log_type warning
log_type notice

# MQTT over TLS on all network interfaces, so the iPhone can connect over Wi-Fi.
listener 8883
cafile $CERTS/ca.crt
certfile $CERTS/server.crt
keyfile $CERTS/server.key
EOF

# --- Let the app trust this broker --------------------------------------------------------------
cp "$CERTS/ca.crt" "$APP_CA"

cat <<EOF

✓ Kitchen simulator is set up.

  In the app: Settings → Smart Kitchen
    Username:  hfc-app
    Password:  $APP_PASSWORD

  The broker's CA certificate was copied into the app (Resources/mqtt-ca.pem).
  Rebuild and reinstall the app from Xcode (⌘R) so it trusts this broker.

  Start the simulator with:  ./simulator/run.sh
EOF

#!/usr/bin/env bash
set -euo pipefail

NODE_ROLE="calls"
DOMAIN="${LIVEKIT_DOMAIN:-livekit-calls.lalapinta.com}"
TURN_DOMAIN="${LIVEKIT_TURN_DOMAIN:-livekit-calls-turn.lalapinta.com}"
LIVEKIT_DIR="${LIVEKIT_DIR:-/opt/lalapinta/livekit}"
LIVEKIT_IMAGE="${LIVEKIT_IMAGE:-livekit/livekit-server:latest}"
CERT_EMAIL="${CERT_EMAIL:-}"

: "${LIVEKIT_API_KEY:?Set LIVEKIT_API_KEY to the existing shared LiveKit API key}"
: "${LIVEKIT_API_SECRET:?Set LIVEKIT_API_SECRET to the existing shared LiveKit API secret}"

if [ "${EUID}" -eq 0 ]; then
  SUDO=""
else
  SUDO="sudo"
fi

. /etc/os-release
case "${ID}" in
  ubuntu|debian) DOCKER_OS="${ID}" ;;
  *) echo "Unsupported OS: ${ID}. Use Ubuntu or Debian."; exit 1 ;;
esac

echo "Installing base packages..."
$SUDO apt-get update
$SUDO apt-get install -y ca-certificates curl gnupg openssl apt-transport-https debian-keyring debian-archive-keyring

echo "Installing Docker..."
$SUDO rm -f /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.asc
$SUDO install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/${DOCKER_OS}/gpg" | $SUDO tee /etc/apt/keyrings/docker.asc >/dev/null
$SUDO chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/${DOCKER_OS} ${VERSION_CODENAME} stable" | $SUDO tee /etc/apt/sources.list.d/docker.list >/dev/null
$SUDO apt-get update
$SUDO apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
$SUDO systemctl enable docker
$SUDO systemctl start docker

echo "Installing Caddy and Certbot..."
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor | $SUDO tee /usr/share/keyrings/caddy-stable-archive-keyring.gpg >/dev/null
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | $SUDO tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null
$SUDO apt-get update
$SUDO apt-get install -y caddy certbot
$SUDO systemctl enable caddy
$SUDO systemctl start caddy

echo "Configuring Caddy for ${DOMAIN} and ACME webroot for ${TURN_DOMAIN}..."
$SUDO mkdir -p /var/www/certbot
$SUDO tee /etc/caddy/Caddyfile >/dev/null <<CADDY
${DOMAIN} {
    reverse_proxy 127.0.0.1:7880
}

http://${TURN_DOMAIN} {
    root * /var/www/certbot
    file_server
}
CADDY
$SUDO caddy validate --config /etc/caddy/Caddyfile
$SUDO systemctl reload caddy

echo "Requesting TURN TLS certificate for ${TURN_DOMAIN}..."
CERTBOT_EMAIL_ARGS=(--register-unsafely-without-email)
if [ -n "${CERT_EMAIL}" ]; then
  CERTBOT_EMAIL_ARGS=(--email "${CERT_EMAIL}")
fi

if [ ! -f "/etc/letsencrypt/live/${TURN_DOMAIN}/fullchain.pem" ]; then
  $SUDO certbot certonly \
    --webroot -w /var/www/certbot \
    -d "${TURN_DOMAIN}" \
    --non-interactive --agree-tos "${CERTBOT_EMAIL_ARGS[@]}"
else
  echo "TURN certificate already exists for ${TURN_DOMAIN}"
fi

echo "Writing LiveKit configuration..."
$SUDO mkdir -p "${LIVEKIT_DIR}"
$SUDO tee "${LIVEKIT_DIR}/livekit.yaml" >/dev/null <<CONFIG
port: 7880
rtc:
  tcp_port: 7881
  port_range_start: 50000
  port_range_end: 60000
  use_external_ip: true
turn:
  enabled: true
  domain: ${TURN_DOMAIN}
  cert_file: /etc/letsencrypt/live/${TURN_DOMAIN}/fullchain.pem
  key_file: /etc/letsencrypt/live/${TURN_DOMAIN}/privkey.pem
  tls_port: 5349
  udp_port: 3478
keys:
  "${LIVEKIT_API_KEY}": "${LIVEKIT_API_SECRET}"
CONFIG

$SUDO tee "${LIVEKIT_DIR}/docker-compose.yml" >/dev/null <<CONFIG
version: "3"
services:
  livekit:
    image: ${LIVEKIT_IMAGE}
    command: --config /etc/livekit.yaml
    volumes:
      - ./livekit.yaml:/etc/livekit.yaml:ro
      - /etc/letsencrypt:/etc/letsencrypt:ro
    network_mode: host
    restart: unless-stopped
CONFIG

$SUDO tee "${LIVEKIT_DIR}/livekit-credentials.txt" >/dev/null <<CONFIG
NODE_ROLE=${NODE_ROLE}
API_KEY=${LIVEKIT_API_KEY}
API_SECRET=${LIVEKIT_API_SECRET}
LIVEKIT_URL=wss://${DOMAIN}
LIVEKIT_TURN_DOMAIN=${TURN_DOMAIN}
CONFIG
$SUDO chmod 600 "${LIVEKIT_DIR}/livekit-credentials.txt"

echo "Installing certificate renewal hook..."
$SUDO mkdir -p /etc/letsencrypt/renewal-hooks/deploy
$SUDO tee "/etc/letsencrypt/renewal-hooks/deploy/restart-livekit-${NODE_ROLE}.sh" >/dev/null <<HOOK
#!/usr/bin/env bash
set -euo pipefail
cd "${LIVEKIT_DIR}"
docker compose restart livekit
HOOK
$SUDO chmod +x "/etc/letsencrypt/renewal-hooks/deploy/restart-livekit-${NODE_ROLE}.sh"

echo "Starting LiveKit ${NODE_ROLE} node..."
cd "${LIVEKIT_DIR}"
$SUDO docker compose pull
$SUDO docker compose up -d

echo "LiveKit ${NODE_ROLE} node configured."
$SUDO docker compose ps
curl -fsSI "https://${DOMAIN}" | head -n 1 || true
echo "Logs: cd ${LIVEKIT_DIR} && sudo docker compose logs -f"


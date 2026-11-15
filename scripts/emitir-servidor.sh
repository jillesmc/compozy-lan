#!/usr/bin/env bash
# Reemite o certificado do servidor com os IPs que a Wi-Fi tem AGORA e recarrega o nginx.
#
# Quem chama e' o NetworkManager (scripts/instalar-dispatcher.sh), toda vez que uma interface ganha
# IP: Wi-Fi de casa, de cafe, ou o hotspot (10.42.0.1). Rodar na mao nao faz mal; se os IPs nao
# mudaram, nao faz nada.
#
# O nginx escuta em 0.0.0.0:443, entao trocar de rede nao recria o container. Quem fecha a porta
# no cabo, na VPN e nas bridges do Docker e' o ufw (README, "Firewall").
#
#   bash scripts/emitir-servidor.sh             # IPs atuais das interfaces Wi-Fi
#   bash scripts/emitir-servidor.sh --forcar    # reemite mesmo sem mudanca
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
source "$AQUI/scripts/lib.sh"
SCA="$AQUI/ca-servidor"
NGINX="$AQUI/ca/nginx"
FORCAR="${1:-}"

[ -f "$SCA/ca.key" ] || { echo "ERRO: CA de servidor nao existe. Rode scripts/criar-ca-servidor.sh."; exit 3; }
mkdir -p "$NGINX"

# O NetworkManager dispara varios eventos seguidos ao subir uma rede.
exec 9>"$SCA/.lock"
flock 9

IPS="$(ips_lan | tr '\n' ' ')"
IPS="${IPS% }"

# Icones com badge do IP (servidos do disco, sem reload). Falhar aqui nao impede o certificado.
bash "$AQUI/scripts/gerar-icones.sh" || echo "  AVISO: icones nao atualizados (scripts/gerar-icones.sh)"

if [ "$FORCAR" != "--forcar" ] && [ "$(cat "$SCA/ips" 2>/dev/null)" = "$IPS" ] \
   && openssl verify -CAfile "$SCA/ca.crt" "$NGINX/server.crt" >/dev/null 2>&1 \
   && openssl x509 -in "$NGINX/server.crt" -noout -checkend $((30 * 86400)) >/dev/null; then
  echo "IPs iguais (${IPS:-nenhum}); certificado mantido."
  exit 0
fi

# loopback entra sempre: deixa o testar.sh e o nginx subirem mesmo sem Wi-Fi.
SAN=""
for ip in $IPS; do SAN+="IP:$ip,"; done
SAN+="IP:127.0.0.1,DNS:localhost"

echo "=== certificado do servidor para: ${IPS:-(sem Wi-Fi, so loopback)} ==="

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

openssl req -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
  -config <(printf '%s' "$OPENSSL_MIN") -subj "/CN=compozy-lan" \
  -keyout "$TMP/server.key" -out "$TMP/server.csr" 2>/dev/null

# 397 dias: abaixo do limite que navegadores aplicam a certificado de servidor. Como a maquina
# reemite a cada rede e a 30 dias do fim, o prazo nunca e' alcancado na pratica.
openssl x509 -req -in "$TMP/server.csr" -CA "$SCA/ca.crt" -CAkey "$SCA/ca.key" \
  -set_serial "0x$(openssl rand -hex 15)" -days 397 -sha256 -out "$TMP/server.crt" \
  -extfile <(printf '%s\n' \
    "basicConstraints = CA:FALSE" \
    "keyUsage = critical, digitalSignature" \
    "extendedKeyUsage = serverAuth" \
    "subjectKeyIdentifier = hash" \
    "authorityKeyIdentifier = keyid" \
    "subjectAltName = $SAN") 2>/dev/null

chmod 600 "$TMP/server.key"
mv "$TMP/server.key" "$NGINX/server.key"
mv "$TMP/server.crt" "$NGINX/server.crt"
printf '%s' "$IPS" > "$SCA/ips"

echo "  SAN: $(openssl x509 -in "$NGINX/server.crt" -noout -ext subjectAltName | tail -1 | sed 's/^ *//')"

if [ "$(timeout 30 docker inspect -f '{{.State.Running}}' compozy-lan 2>/dev/null)" = "true" ]; then
  timeout 30 docker exec compozy-lan nginx -s reload
  echo "  nginx recarregado"
else
  echo "  nginx parado; o certificado novo vale quando ele subir"
fi

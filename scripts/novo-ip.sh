#!/usr/bin/env bash
# Reemite o certificado do servidor para um IP novo e recarrega o nginx.
#
# POR QUE ISTO EXISTE: o certificado do servidor carrega o IP no SAN. Quando a maquina troca
# de rede (casa <-> trabalho), o IP muda e o Chrome passa a recusar o certificado.
#
# O CERTIFICADO DO CELULAR NAO MUDA. O pareamento e' permanente; so o endereco se move.
#
#   bash scripts/novo-ip.sh 192.168.1.50
#   bash scripts/novo-ip.sh                 # descobre o IP atual sozinho
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
SEM_RELOAD=""
IP=""

for arg in "$@"; do
  case "$arg" in
    --sem-reload) SEM_RELOAD=1 ;;
    *) IP="$arg" ;;
  esac
done

[ -n "$IP" ] || IP="$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K\S+' || true)"
[ -n "$IP" ] || { echo "ERRO: nao descobri o IP. Passe como argumento."; exit 2; }
[ -f "$CA/ca.key" ] || { echo "ERRO: CA nao existe. Rode scripts/criar-ca.sh primeiro."; exit 3; }

echo "=== reemitindo o certificado do servidor para $IP ==="

# localhost entra junto de proposito: deixa o `curl` de teste rodar aqui da maquina
# sem precisar do IP, e nao amplia nada.
export SAN="IP:$IP,IP:127.0.0.1,DNS:localhost"

mkdir -p "$CA/nginx"
openssl req -new -nodes -newkey rsa:2048 -sha256 \
  -config "$CA/openssl.cnf" -subj "/CN=$IP" \
  -keyout "$CA/server.key.novo" -out "$CA/server.csr" 2>/dev/null

openssl ca -batch -config "$CA/openssl.cnf" -extensions v3_servidor \
  -days 3650 -notext -in "$CA/server.csr" -out "$CA/server.crt.novo"

mv "$CA/server.key.novo" "$CA/nginx/server.key"
mv "$CA/server.crt.novo" "$CA/nginx/server.crt"
rm -f "$CA/server.csr"
chmod 600 "$CA/nginx/server.key"

echo "  SAN agora: $(openssl x509 -in "$CA/nginx/server.crt" -noout -ext subjectAltName | tail -1 | sed 's/^ *//')"

# O compose le .env sozinho. Gravar aqui evita ter que lembrar de exportar IP_LAN
# em todo comando, inclusive num `docker compose ps` solto.
printf 'IP_LAN=%s\n' "$IP" > "$AQUI/.env"

if [ -z "$SEM_RELOAD" ]; then
  # O nginx escuta num IP especifico, entao trocar de rede exige RECRIAR, nao so recarregar.
  echo "=== recriando o nginx no IP novo ==="
  (cd "$AQUI" && timeout 240 docker compose up -d --force-recreate)
fi

echo
echo "Pronto. Acesse https://$IP no aparelho pareado."
echo "O certificado do celular continua valendo; nada a reinstalar la."

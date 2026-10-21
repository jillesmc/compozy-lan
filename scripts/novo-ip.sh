#!/usr/bin/env bash
# Reemite o certificado do servidor para os IPs em que o nginx deve atender e recria o container.
#
# POR QUE ISTO EXISTE: o certificado do servidor carrega os IPs no SAN, e o nginx escuta em cada
# IP explicitamente. Passando TODOS os IPs das redes onde a maquina costuma estar (casa, trabalho,
# hotspot), nao e' preciso rodar isto de novo ao trocar de rede.
#
# Escutar num IP que nao existe naquele momento exige net.ipv4.ip_nonlocal_bind=1 no host
# (ver README). Sem isso, o nginx so sobe quando TODOS os IPs estiverem presentes.
#
# O CERTIFICADO DO CELULAR NAO MUDA. O pareamento e' permanente; so os enderecos se movem.
#
#   bash scripts/novo-ip.sh 10.42.0.1 192.168.0.173   # varios IPs
#   bash scripts/novo-ip.sh 192.168.1.50               # um IP so
#   bash scripts/novo-ip.sh                            # so o IP atual, descoberto sozinho
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
SEM_RELOAD=""
IPS=()

for arg in "$@"; do
  case "$arg" in
    --sem-reload) SEM_RELOAD=1 ;;
    *) IPS+=("$arg") ;;
  esac
done

if [ "${#IPS[@]}" -eq 0 ]; then
  atual="$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K\S+' || true)"
  [ -n "$atual" ] || { echo "ERRO: nao descobri o IP. Passe como argumento."; exit 2; }
  IPS=("$atual")
fi
[ -f "$CA/ca.key" ] || { echo "ERRO: CA nao existe. Rode scripts/criar-ca.sh primeiro."; exit 3; }

for ip in "${IPS[@]}"; do
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "ERRO: '$ip' nao e' um IPv4."; exit 2; }
done

echo "=== reemitindo o certificado do servidor para: ${IPS[*]} ==="

# localhost entra junto de proposito: deixa o `curl` de teste rodar aqui da maquina
# sem precisar do IP, e nao amplia nada.
SAN=""
LISTEN=""
for ip in "${IPS[@]}"; do
  SAN+="IP:$ip,"
  LISTEN+="listen $ip:443 ssl; "
done
export SAN="${SAN}IP:127.0.0.1,DNS:localhost"

mkdir -p "$CA/nginx"
openssl req -new -nodes -newkey rsa:2048 -sha256 \
  -config "$CA/openssl.cnf" -subj "/CN=${IPS[0]}" \
  -keyout "$CA/server.key.novo" -out "$CA/server.csr" 2>/dev/null

openssl ca -batch -config "$CA/openssl.cnf" -extensions v3_servidor \
  -days 3650 -notext -in "$CA/server.csr" -out "$CA/server.crt.novo"

mv "$CA/server.key.novo" "$CA/nginx/server.key"
mv "$CA/server.crt.novo" "$CA/nginx/server.crt"
rm -f "$CA/server.csr"
chmod 600 "$CA/nginx/server.key"

echo "  SAN agora: $(openssl x509 -in "$CA/nginx/server.crt" -noout -ext subjectAltName | tail -1 | sed 's/^ *//')"

# O compose le este arquivo sozinho. IP_LAN e' a lista usada pelos scripts; LISTEN sao as
# diretivas que o template do nginx recebe prontas, uma por IP.
{
  printf 'IP_LAN="%s"\n' "${IPS[*]}"
  printf 'LISTEN="%s"\n' "${LISTEN% }"
} > "$AQUI/.env"

if [ -z "$SEM_RELOAD" ]; then
  # O nginx escuta em IPs especificos, entao trocar a lista exige RECRIAR, nao so recarregar.
  echo "=== recriando o nginx ==="
  (cd "$AQUI" && timeout 240 docker compose up -d --force-recreate)
fi

echo
for ip in "${IPS[@]}"; do echo "Acesse https://$ip no aparelho pareado, quando estiver nessa rede."; done
echo "O certificado do celular continua valendo; nada a reinstalar la."

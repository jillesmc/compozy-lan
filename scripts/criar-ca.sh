#!/usr/bin/env bash
# Cria a CA propria e o primeiro certificado de servidor. Roda UMA vez.
#
# A chave gerada aqui (ca/ca.key) e' o direito de parear um aparelho. Quem tiver ela,
# emite acesso. Por isso: chmod 600, e ca/ inteiro fora do git.
#
#   bash scripts/criar-ca.sh [ip]      # ip default: descoberto da interface padrao
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
IP="${1:-$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oP 'src \K\S+' || true)}"

# O openssl.cnf tem `subjectAltName = $ENV::SAN` na secao do servidor, e o OpenSSL le o
# arquivo INTEIRO mesmo quando usamos outra secao. Sem isto, todo comando falha com
# "variable has no value". Quem define o valor de verdade e' o novo-ip.sh.
export SAN="${SAN:-DNS:nao-usado}"

[ -n "$IP" ] || { echo "ERRO: nao descobri o IP. Passe como argumento: bash $0 192.168.0.173"; exit 2; }

if [ -f "$CA/ca.key" ]; then
  echo "ERRO: $CA/ca.key ja existe."
  echo "Recriar a CA invalida TODOS os aparelhos pareados. Se e' isso mesmo, mova ca/ para outro lugar antes."
  exit 3
fi

echo "=== IP do servidor: $IP ==="

# ca/ fica fora do git, entao o openssl.cnf versionado e' um template sem caminho fixo.
# Numa maquina nova, ele vira ca/openssl.cnf apontando para o ca/ desta copia.
mkdir -p "$CA"
if [ ! -f "$CA/openssl.cnf" ]; then
  sed "s#@CA_DIR@#$CA#" "$AQUI/openssl.cnf.template" > "$CA/openssl.cnf"
fi

# estado do banco do `openssl ca`
: > "$CA/index.txt"
echo 1000 > "$CA/serial"
echo 1000 > "$CA/crlnumber"
# ca/nginx/ e' a unica pasta montada no container. ca.key NAO entra la.
mkdir -p "$CA/newcerts" "$CA/clientes" "$CA/nginx"

echo "=== 1/4 chave e certificado da CA (10 anos) ==="
openssl req -x509 -new -nodes -newkey rsa:4096 -sha256 -days 3650 \
  -config "$CA/openssl.cnf" -extensions v3_ca \
  -subj "/CN=Compozy LAN CA" \
  -keyout "$CA/ca.key" -out "$CA/ca.crt"
chmod 600 "$CA/ca.key"
cp "$CA/ca.crt" "$CA/nginx/ca.crt"   # o nginx precisa dela para validar cliente

echo "=== 2/4 CRL vazia (nenhum aparelho revogado ainda) ==="
# Sem isto o nginx nao sobe: ssl_crl exige arquivo existente.
openssl ca -batch -config "$CA/openssl.cnf" -gencrl -out "$CA/nginx/crl.pem" -extensions crl_ext

echo "=== 3/4 certificado do servidor, com o IP no SAN ==="
bash "$AQUI/scripts/novo-ip.sh" "$IP" --sem-reload

echo "=== 4/4 conferencia ==="
openssl x509 -in "$CA/nginx/server.crt" -noout -subject -ext subjectAltName | sed 's/^/  /'

cat <<EOF

CA criada.

  ca/ca.key           <- o direito de parear. chmod 600, nunca sai daqui, nunca vai ao celular
  ca/ca.crt           <- este SIM vai para o celular, como "Certificado CA"
  ca/nginx/server.crt <- certificado do servidor, valido para o IP $IP
  ca/nginx/           <- a UNICA pasta montada no container

Proximo passo:  bash scripts/parear.sh <nome-do-aparelho>
EOF

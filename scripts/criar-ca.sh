#!/usr/bin/env bash
# Cria a CA de CLIENTE, a que pareia aparelhos. Roda UMA vez, e so na maquina principal.
#
# A chave gerada aqui (ca/ca.key) e' o direito de parear um aparelho. Quem tiver ela,
# emite acesso. Por isso: chmod 600, e ca/ inteiro fora do git. A outra maquina recebe so
# ca.crt e crl.pem (README, "Duas maquinas").
#
#   bash scripts/criar-ca.sh
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"

if [ -f "$CA/ca.key" ]; then
  echo "ERRO: $CA/ca.key ja existe."
  echo "Recriar a CA invalida TODOS os aparelhos pareados. Se e' isso mesmo, mova ca/ para outro lugar antes."
  exit 3
fi
if [ -f "$CA/nginx/ca.crt" ]; then
  echo "ERRO: esta maquina e' a SECUNDARIA: tem ca/nginx/ca.crt copiado da principal, sem a chave."
  echo "Criar uma CA aqui faria o celular parar de entrar. Pareie e revogue na maquina principal."
  exit 3
fi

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

echo "=== 1/2 chave e certificado da CA de cliente (10 anos) ==="
openssl req -x509 -new -nodes -newkey rsa:4096 -sha256 -days 3650 \
  -config "$CA/openssl.cnf" -extensions v3_ca \
  -subj "/CN=Compozy LAN CA" \
  -keyout "$CA/ca.key" -out "$CA/ca.crt"
chmod 600 "$CA/ca.key"
cp "$CA/ca.crt" "$CA/nginx/ca.crt"   # o nginx precisa dela para validar cliente

echo "=== 2/2 CRL vazia (nenhum aparelho revogado ainda) ==="
# Sem isto o nginx nao sobe: ssl_crl exige arquivo existente.
openssl ca -batch -config "$CA/openssl.cnf" -gencrl -out "$CA/nginx/crl.pem" -extensions crl_ext

cat <<EOF

CA de cliente criada.

  ca/ca.key        <- o direito de parear. chmod 600, nunca sai daqui, nunca vai ao celular
  ca/nginx/ca.crt  <- o nginx valida o certificado do aparelho contra ela

Proximo passo:  bash scripts/criar-ca-servidor.sh
EOF

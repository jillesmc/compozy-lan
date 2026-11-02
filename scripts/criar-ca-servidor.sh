#!/usr/bin/env bash
# Cria a CA de SERVIDOR, restrita a IPs privados. Roda UMA vez; a outra maquina recebe uma
# copia de ca-servidor/ (README, "Duas maquinas").
#
# POR QUE UMA CA SEPARADA DE ca/: o certificado do servidor e' reemitido sozinho a cada rede nova
# (scripts/emitir-servidor.sh, chamado pelo NetworkManager), entao a chave que assina precisa
# estar disponivel sem interacao, e nas duas maquinas. A chave de ca/ e' o direito de parear e
# nao pode ter essa exposicao.
#
# POR QUE nameConstraints: e' o unico lugar do X.509 que aceita FAIXA de IP; o SAN do servidor so
# aceita IP por IP. Com a restricao, esta CA so assina algo valido para 10/8, 172.16/12,
# 192.168/16 e loopback. Se a chave vazar, nao serve para se passar por site da internet.
#
#   bash scripts/criar-ca-servidor.sh
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
source "$AQUI/scripts/lib.sh"
SCA="$AQUI/ca-servidor"

if [ -f "$SCA/ca.key" ]; then
  echo "ERRO: $SCA/ca.key ja existe."
  echo "Recriar obriga a reinstalar a CA de servidor no celular. Se e' isso mesmo, mova ca-servidor/ antes."
  exit 3
fi

mkdir -p "$SCA"
chmod 700 "$SCA"

echo "=== CA de servidor (10 anos), restrita a IPs privados ==="
openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 -sha256 -days 3650 \
  -config <(printf '%s' "$OPENSSL_MIN") -subj "/CN=Compozy LAN Servidor CA" \
  -addext "basicConstraints=critical,CA:true,pathlen:0" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash" \
  -addext "nameConstraints=critical,permitted;IP:10.0.0.0/255.0.0.0,permitted;IP:172.16.0.0/255.240.0.0,permitted;IP:192.168.0.0/255.255.0.0,permitted;IP:127.0.0.0/255.0.0.0,permitted;DNS:localhost" \
  -keyout "$SCA/ca.key" -out "$SCA/ca.crt" 2>/dev/null
chmod 600 "$SCA/ca.key"

openssl x509 -in "$SCA/ca.crt" -noout -ext nameConstraints | sed 's/^/  /'

echo "=== primeiro certificado do servidor ==="
bash "$AQUI/scripts/emitir-servidor.sh" --forcar

cat <<EOF

CA de servidor criada.

  ca-servidor/ca.crt  <- vai para o celular, como "Certificado CA". UMA vez, vale para as duas maquinas
  ca-servidor/ca.key  <- assina o certificado do servidor a cada rede nova. Copie so para a outra maquina

Proximo passo:  bash scripts/instalar-dispatcher.sh
EOF

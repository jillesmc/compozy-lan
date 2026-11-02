#!/usr/bin/env bash
# Revoga o acesso de um aparelho. Vale na hora, sem derrubar o nginx.
#
# Use quando perder o celular, trocar de aparelho, ou tirar acesso de alguem.
#
#   bash scripts/revogar.sh celular-antigo
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
NOME="${1:-}"

[ -f "$CA/ca.key" ] || { echo "ERRO: a CA de cliente nao esta nesta maquina. Revogue na principal."; exit 3; }
[ -n "$NOME" ] || {
  echo "uso: bash $0 <nome-do-aparelho>"
  echo
  echo "pareados hoje:"
  ls -1 "$CA/clientes"/*.p12 2>/dev/null | xargs -rn1 basename | sed 's/\.p12$/  /' | sed 's/^/  /' || echo "  (nenhum)"
  exit 2
}

[ -f "$CA/clientes/$NOME.crt" ] || { echo "ERRO: '$NOME' nao esta pareado."; exit 3; }

echo "=== revogando '$NOME' ==="
openssl ca -batch -config "$CA/openssl.cnf" -revoke "$CA/clientes/$NOME.crt"

echo "=== regerando a CRL ==="
# -out no mesmo caminho trunca o arquivo existente em vez de trocar o inode,
# entao o bind mount do container continua valendo sem recriar.
openssl ca -batch -config "$CA/openssl.cnf" -gencrl -out "$CA/nginx/crl.pem" -extensions crl_ext

# O .p12 e a chave saem daqui: nao ha motivo para guardar credencial revogada.
rm -f "$CA/clientes/$NOME.p12" "$CA/clientes/$NOME.key"

if timeout 60 docker compose -f "$AQUI/docker-compose.yml" ps --status running 2>/dev/null | grep -q compozy-lan; then
  echo "=== recarregando o nginx (sem derrubar conexao de quem esta dentro) ==="
  timeout 60 docker compose -f "$AQUI/docker-compose.yml" exec -T nginx nginx -s reload
  echo "  ok"
else
  echo "  nginx parado; a CRL nova vale quando ele subir"
fi

echo
echo "'$NOME' nao entra mais NESTA maquina. Na outra, copie a CRL e de reload:"
echo "  scp $CA/nginx/crl.pem <outra>:<compozy-lan>/ca/nginx/crl.pem"
echo "  ssh <outra> docker exec compozy-lan nginx -s reload"
echo
echo "Conferir os revogados com:"
echo "  openssl crl -in $CA/nginx/crl.pem -noout -text | grep -A2 'Serial Number'"

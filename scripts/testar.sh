#!/usr/bin/env bash
# Conferencia de ponta a ponta. Roda depois de qualquer mudanca.
#
# O teste que importa e' o 4: sem certificado, nao entra. Se ele passar com 200,
# o pareamento nao esta valendo e o resto nao interessa.
#
#   bash scripts/testar.sh
set -uo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
# IP_LAN e' a lista de IPs configurados (scripts/novo-ip.sh). Os testes de rede usam o primeiro
# que existe agora numa interface: em casa um, no trabalho outro.
read -r -a IPS <<< "$(grep -oP '^IP_LAN="?\K[^"]*' "$AQUI/.env" 2>/dev/null || true)"
IP=""
for candidato in "${IPS[@]}"; do
  if ip -4 -o addr show 2>/dev/null | grep -q " inet $candidato/"; then IP="$candidato"; break; fi
done
falhas=0

ok()   { printf '  \033[32mOK\033[0m    %s\n' "$1"; }
nok()  { printf '  \033[31mFALHA\033[0m %s\n' "$1"; falhas=$((falhas+1)); }

[ "${#IPS[@]}" -gt 0 ] || { echo "ERRO: nenhum IP configurado. Rode scripts/novo-ip.sh <ip> [<ip>...]"; exit 2; }
[ -n "$IP" ] || { echo "ERRO: nenhum dos IPs configurados (${IPS[*]}) existe agora numa interface."; exit 2; }

echo "=== configurados: ${IPS[*]}   |   alvo agora: https://$IP ==="
echo

echo "1. container no ar"
if (cd "$AQUI" && timeout 60 docker compose ps --status running 2>/dev/null | grep -q compozy-lan); then
  ok "nginx rodando"
else
  nok "nginx parado"
fi

echo "2. o nginx escuta SO nos IPs configurados"
esc=$(timeout 30 ss -ltn 2>/dev/null | awk '$4 ~ /:443$/ {print $4}' | sort | tr '\n' ' ')
esperado=$(printf '%s:443\n' "${IPS[@]}" | sort | tr '\n' ' ')
case "$esc" in
  "$esperado") ok "${esc% }" ;;
  "") nok "nada escutando em 443" ;;
  *) nok "escutando em '${esc% }', esperado '${esperado% }' (falta ip_nonlocal_bind? ver README)" ;;
esac

echo "3. o Compozy continua em loopback"
lo=$(timeout 30 ss -ltn 2>/dev/null | awk '$4 ~ /:2123$/ {print $4}')
if [ "$lo" = "127.0.0.1:2123" ]; then ok "$lo"; else nok "esperado 127.0.0.1:2123, achei '$lo'"; fi

echo "4. SEM certificado de cliente: tem que recusar   <- o teste que vale"
codigo=$(timeout 60 curl -sS -o /dev/null -w '%{http_code}' --cacert "$CA/ca.crt" "https://$IP/" 2>/dev/null)
case "$codigo" in
  400|496|000) ok "recusado (http=$codigo, nginx barrou antes de chegar no Compozy)" ;;
  200) nok "ENTROU SEM CERTIFICADO. O pareamento nao esta valendo." ;;
  *) nok "resposta inesperada: http=$codigo" ;;
esac

echo "5. COM certificado de cliente: tem que entrar"
if [ -f "$CA/clientes/teste.crt" ]; then
  codigo=$(timeout 60 curl -sS -o /dev/null -w '%{http_code}' \
    --cacert "$CA/ca.crt" --cert "$CA/clientes/teste.crt" --key "$CA/clientes/teste.key" \
    "https://$IP/" 2>/dev/null)
  if [ "$codigo" = "200" ]; then ok "http=200, a UI do Compozy respondeu"; else nok "http=$codigo"; fi
else
  echo "       pulado: nao existe o aparelho 'teste'. Crie com: bash scripts/parear.sh teste"
fi

echo "5b. asset de UI com header Origin, como o navegador do celular manda"
# Este e' o teste da tela branca. O index.html passa mesmo quebrado; quem revela o
# problema e' um /assets/*.js, que e' modulo ES e sempre viaja com Origin.
if [ -f "$CA/clientes/teste.crt" ]; then
  ASSET=$(timeout 60 curl -s --cacert "$CA/ca.crt" \
    --cert "$CA/clientes/teste.crt" --key "$CA/clientes/teste.key" "https://$IP/" \
    | grep -o '/assets/[a-zA-Z0-9_.-]*\.js' | head -1)
  if [ -z "$ASSET" ]; then
    nok "nao achei nenhum /assets/*.js no index; a pagina raiz veio vazia?"
  else
    resp=$(timeout 60 curl -s -o /dev/null -w '%{http_code} %{header_json}' \
      --cacert "$CA/ca.crt" --cert "$CA/clientes/teste.crt" --key "$CA/clientes/teste.key" \
      -H "Origin: https://$IP" -H 'Sec-Fetch-Site: same-origin' -H 'Sec-Fetch-Dest: script' \
      "https://$IP$ASSET" 2>/dev/null)
    codigo="${resp%% *}"
    case "$codigo" in
      200)
        if printf '%s' "$resp" | grep -q "https://$IP"; then
          ok "http=200 e Access-Control-Allow-Origin aponta para https://$IP"
        else
          nok "http=200 mas o Access-Control-Allow-Origin nao foi corrigido na volta"
        fi
        ;;
      403) nok "403 'origin not allowed': a reescrita de Host/Origin nao esta valendo" ;;
      *)   nok "http=$codigo em $ASSET" ;;
    esac
  fi
fi

echo "6. o certificado do servidor cobre todos os IPs configurados"
san=$(openssl x509 -in "$CA/nginx/server.crt" -noout -ext subjectAltName 2>/dev/null)
for ip in "${IPS[@]}"; do
  if printf '%s' "$san" | grep -q "IP Address:$ip\b"; then
    ok "SAN tem $ip"
  else
    nok "SAN nao cobre $ip. Rode: bash scripts/novo-ip.sh ${IPS[*]}"
  fi
done

echo "7. o Compozy nao foi afetado"
if [ "$(timeout 30 systemctl --user is-active compozy 2>/dev/null)" = "active" ]; then
  ok "compozy.service active"
else
  nok "compozy.service nao esta active"
fi

echo
if [ "$falhas" -eq 0 ]; then
  echo "Tudo certo. Acesse https://$IP no aparelho pareado, pelo Chrome."
else
  echo "$falhas verificacao(oes) falharam."
  exit 1
fi

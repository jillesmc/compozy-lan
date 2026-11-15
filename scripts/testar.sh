#!/usr/bin/env bash
# Conferencia de ponta a ponta. Roda depois de qualquer mudanca.
#
# O teste que importa e' o 4: sem certificado, nao entra. Se ele passar com 200,
# o pareamento nao esta valendo e o resto nao interessa.
#
#   bash scripts/testar.sh
set -uo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
source "$AQUI/scripts/lib.sh"
CA="$AQUI/ca"
SCA="$AQUI/ca-servidor"
CLI="$CA/clientes/teste"
# Os testes HTTPS usam o IP da Wi-Fi que existe agora; sem Wi-Fi, loopback (o cert tambem cobre).
read -r -a IPS <<< "$(ips_lan | tr '\n' ' ')"
IP="${IPS[0]:-127.0.0.1}"
falhas=0

ok()   { printf '  \033[32mOK\033[0m    %s\n' "$1"; }
nok()  { printf '  \033[31mFALHA\033[0m %s\n' "$1"; falhas=$((falhas+1)); }

[ -f "$SCA/ca.crt" ] || { echo "ERRO: CA de servidor nao existe. Rode scripts/criar-ca-servidor.sh"; exit 2; }

echo "=== interfaces: $(ifaces_lan | tr '\n' ' ')  |  IPs: ${IPS[*]:-nenhum}  |  alvo: https://$IP ==="
echo

echo "1. container no ar"
if [ "$(timeout 30 docker inspect -f '{{.State.Running}}' compozy-lan 2>/dev/null)" = "true" ]; then
  ok "nginx rodando"
else
  nok "nginx parado"
fi

echo "2. o nginx escuta em todas as interfaces (o ufw filtra)"
esc=$(timeout 30 ss -ltn 2>/dev/null | awk '$4 ~ /:443$/ {print $4}' | sort -u | tr '\n' ' ')
if [ "${esc% }" = "0.0.0.0:443" ]; then ok "0.0.0.0:443"; else nok "esperado 0.0.0.0:443, achei '${esc% }'"; fi

echo "3. o Compozy continua em loopback"
lo=$(timeout 30 ss -ltn 2>/dev/null | awk '$4 ~ /:2123$/ {print $4}')
if [ "$lo" = "127.0.0.1:2123" ]; then ok "$lo"; else nok "esperado 127.0.0.1:2123, achei '$lo'"; fi

echo "4. SEM certificado de cliente: tem que recusar   <- o teste que vale"
codigo=$(timeout 60 curl -sS -o /dev/null -w '%{http_code}' --cacert "$SCA/ca.crt" "https://$IP/" 2>/dev/null)
case "$codigo" in
  400|496|000) ok "recusado (http=$codigo, nginx barrou antes de chegar no Compozy)" ;;
  200) nok "ENTROU SEM CERTIFICADO. O pareamento nao esta valendo." ;;
  *) nok "resposta inesperada: http=$codigo" ;;
esac

echo "5. COM certificado de cliente: tem que entrar (e o celular confia no servidor)"
if [ -f "$CLI.crt" ]; then
  # --cacert com a CA de servidor: se isto passa, o Chrome com essa CA instalada tambem aceita o IP.
  codigo=$(timeout 60 curl -sS -o /dev/null -w '%{http_code}' \
    --cacert "$SCA/ca.crt" --cert "$CLI.crt" --key "$CLI.key" "https://$IP/" 2>/dev/null)
  if [ "$codigo" = "200" ]; then ok "http=200, a UI do Compozy respondeu"; else nok "http=$codigo"; fi
else
  echo "       pulado: nao existe o aparelho 'teste' (normal na maquina secundaria)."
fi

echo "5b. asset de UI com header Origin, como o navegador do celular manda"
# Este e' o teste da tela branca. O index.html passa mesmo quebrado; quem revela o
# problema e' um /assets/*.js, que e' modulo ES e sempre viaja com Origin.
if [ -f "$CLI.crt" ]; then
  ASSET=$(timeout 60 curl -s --cacert "$SCA/ca.crt" --cert "$CLI.crt" --key "$CLI.key" "https://$IP/" \
    | grep -o '/assets/[a-zA-Z0-9_.-]*\.js' | head -1)
  if [ -z "$ASSET" ]; then
    nok "nao achei nenhum /assets/*.js no index; a pagina raiz veio vazia?"
  else
    resp=$(timeout 60 curl -s -o /dev/null -w '%{http_code} %{header_json}' \
      --cacert "$SCA/ca.crt" --cert "$CLI.crt" --key "$CLI.key" \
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

echo "6. o certificado do servidor cobre os IPs atuais"
san=$(openssl x509 -in "$CA/nginx/server.crt" -noout -ext subjectAltName 2>/dev/null)
for ip in "${IPS[@]}"; do
  if printf '%s' "$san" | grep -q "IP Address:$ip\b"; then
    ok "SAN tem $ip"
  else
    nok "SAN nao cobre $ip. Rode: bash scripts/emitir-servidor.sh (o gancho do NetworkManager esta instalado?)"
  fi
done

echo "7. a CA de servidor NAO consegue assinar IP publico (nameConstraints)"
# Assina um certificado para 8.8.8.8 e confere que a cadeia e' recusada. Se aceitar, uma chave
# vazada de ca-servidor/ serviria para se passar por qualquer IP no celular.
tmp=$(mktemp -d)
openssl req -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 -config <(printf '%s' "$OPENSSL_MIN") \
  -subj /CN=prova -keyout "$tmp/k" -out "$tmp/csr" 2>/dev/null
openssl x509 -req -in "$tmp/csr" -CA "$SCA/ca.crt" -CAkey "$SCA/ca.key" -set_serial 1 -days 1 \
  -extfile <(echo "subjectAltName = IP:8.8.8.8") -out "$tmp/crt" 2>/dev/null
# Em variavel: com pipefail, o exit != 0 do verify (o esperado) derrubaria o if.
veredito=$(openssl verify -CAfile "$SCA/ca.crt" "$tmp/crt" 2>&1)
if printf '%s' "$veredito" | grep -q "permitted subtree violation"; then
  ok "8.8.8.8 recusado: permitted subtree violation"
else
  nok "a CA assinou 8.8.8.8 e a cadeia passou"
fi
rm -rf "$tmp"

echo "8. icones com badge: o jogo do IP para o IP, os originais para host sem jogo"
if [ -f "$CLI.crt" ]; then
  for alvo in "$IP" 127.0.0.1; do
    pasta="$AQUI/icons/$alvo"; [ -d "$pasta" ] || pasta="$AQUI/icons/base"
    for f in favicon.svg favicon.ico apple-touch-icon.png icon-192.png icon-512.png icon-maskable-512.png; do
      if timeout 30 curl -fsS --cacert "$SCA/ca.crt" --cert "$CLI.crt" --key "$CLI.key" \
           "https://$alvo/$f" 2>/dev/null | cmp -s - "$pasta/$f"; then
        ok "$alvo/$f = icons/$(basename "$pasta")/$f"
      else
        nok "$alvo/$f nao veio de icons/$(basename "$pasta")/ (rode scripts/gerar-icones.sh)"
      fi
    done
  done
else
  echo "       pulado: nao existe o aparelho 'teste'."
fi

echo
if [ "$falhas" -eq 0 ]; then
  echo "Tudo certo. Acesse https://$IP no aparelho pareado, pelo Chrome."
else
  echo "$falhas verificacao(oes) falharam."
  exit 1
fi

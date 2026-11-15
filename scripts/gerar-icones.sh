#!/usr/bin/env bash
# Icones e favicons com badges, para saber de relance QUAL maquina e QUAL rede e' cada webapp:
#
#   topo, a direita   perfil da maquina: maleta (trabalho) ou casa (pessoal)
#   faixa embaixo     o IP pelo qual o celular entrou, so primeiro e ultimo octeto: "192..173"
#
# Um jogo por IP em icons/<ip>/; o nginx escolhe pelo Host da requisicao (config/default.conf).
# Host sem jogo (ex.: 127.0.0.1) recebe icons/base/, os originais do Compozy em cache: assim
# gerar nao depende do Compozy de pe, e o nginx nunca precisa cair no proxy para um icone.
# Tudo cabe nos 80% centrais, a zona que o Android preserva ao recortar o icone maskable.
#
# Perfil: arquivo `perfil` na raiz (fora do git), com `trabalho` ou `pessoal`.
# Pontual: COMPOZY_LAN_PERFIL=pessoal bash scripts/gerar-icones.sh
#
# Quem chama e' o emitir-servidor.sh, a cada evento de rede; se perfil e IPs nao mudaram, nao faz
# nada. Na mao, depois de trocar o perfil ou quando o Compozy trocar os icones:
#
#   bash scripts/gerar-icones.sh            # so se perfil ou IPs mudaram
#   bash scripts/gerar-icones.sh --forcar   # baixa os originais de novo e refaz tudo
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
source "$AQUI/scripts/lib.sh"
ICONES="$AQUI/icons"
BASE="$ICONES/base"
FORCAR="${1:-}"
ARQUIVOS=(favicon.svg favicon.ico apple-touch-icon.png icon-192.png icon-512.png icon-maskable-512.png)

PERFIL="${COMPOZY_LAN_PERFIL:-$(sed 's/#.*//' "$AQUI/perfil" 2>/dev/null | tr -d ' \t\n' || true)}"
case "$PERFIL" in
  trabalho|pessoal) ;;
  "") echo "AVISO: sem arquivo 'perfil' (trabalho|pessoal); icones sem badge de perfil." >&2 ;;
  *) echo "ERRO: perfil '$PERFIL' invalido; use trabalho ou pessoal." >&2; exit 2 ;;
esac

IPS="$(ips_lan | tr '\n' ' ')"
ESTADO="perfil=$PERFIL ips=${IPS% }"

completa() { local f; for f in "${ARQUIVOS[@]}"; do [ -s "$BASE/$f" ] || return 1; done; }

if [ "$FORCAR" = "--forcar" ] || ! completa; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  baixou=1
  for f in "${ARQUIVOS[@]}"; do
    curl -fsS --max-time 10 -H 'Host: localhost:2123' "http://127.0.0.1:2123/$f" -o "$TMP/$f" \
      || { baixou=0; break; }
  done
  if [ "$baixou" = 1 ]; then
    mkdir -p "$BASE" && mv "$TMP"/* "$BASE/"
  elif completa; then
    echo "AVISO: Compozy fora do ar; usando os originais em cache." >&2
  else
    echo "ERRO: Compozy fora do ar e sem originais em icons/base/." >&2; exit 3
  fi
elif [ "$(cat "$ICONES/.estado" 2>/dev/null)" = "$ESTADO" ]; then
  echo "icones: perfil e IPs iguais; mantidos."
  exit 0
fi

# Simbolos em caixa 100x100, pretos sobre o circulo branco.
case "$PERFIL" in
  trabalho) SIMBOLO='<path d="M36 32V24a6 6 0 0 1 6-6h16a6 6 0 0 1 6 6v8" fill="none" stroke="#000" stroke-width="7"/>
<rect x="12" y="32" width="76" height="52" rx="8"/><rect x="12" y="52" width="76" height="5" fill="#fff"/>' ;;
  pessoal) SIMBOLO='<path d="M50 14L90 50H78V86H60V64H40V86H22V50H10Z"/>' ;;
  *) SIMBOLO='' ;;
esac
# $1 PNG 512 de base, $2 rotulo do IP, $3 saida, $4 atributos extras das badges (contorno).
compor() {
  local perfil=""
  [ -n "$SIMBOLO" ] && perfil="<circle cx=\"352\" cy=\"160\" r=\"62\" fill=\"#fff\" ${4:-}/>
<g transform=\"translate(312 120) scale(0.8)\">$SIMBOLO</g>"
  rsvg-convert -w 512 -h 512 -o "$3" <<EOF
<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<image href="data:image/png;base64,$(base64 -w0 "$1")" width="512" height="512"/>
$perfil
<rect x="106" y="338" width="300" height="60" rx="30" fill="#fff" ${4:-}/>
<text x="256" y="386" text-anchor="middle" font-family="DejaVu Sans Condensed, sans-serif"
  font-weight="bold" font-size="52" fill="#000">$2</text>
</svg>
EOF
}

# O favicon do Compozy e' outra arte (logo sobre transparente, sem o quadrado preto dos icones
# do PWA). Ampliado para 512 so para receber as badges; a saida volta a no maximo 64px.
FAV512="$(mktemp --suffix=.png)"
trap 'rm -f "$FAV512"; rm -rf "${TMP:-}"' EXIT
rsvg-convert -w 512 -h 512 -o "$FAV512" "$BASE/favicon.svg"

for ip in $IPS; do
  d="$ICONES/$ip"
  mkdir -p "$d"
  rotulo="${ip%%.*}..${ip##*.}"
  compor "$BASE/icon-512.png" "$rotulo" "$d/icon-512.png"
  compor "$BASE/icon-maskable-512.png" "$rotulo" "$d/icon-maskable-512.png"
  convert "$d/icon-512.png" -resize 192x192 "$d/icon-192.png"
  convert "$d/icon-maskable-512.png" -resize 180x180 "$d/apple-touch-icon.png"
  # Contorno preto so no favicon: sem o fundo preto, badge branca some em aba de tema claro.
  compor "$FAV512" "$rotulo" "$d/favicon-512.png" 'stroke="#000" stroke-width="20" paint-order="stroke"'
  convert "$d/favicon-512.png" -define icon:auto-resize=48,32,16 "$d/favicon.ico"
  printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64"><image href="data:image/png;base64,%s" width="64" height="64"/></svg>' \
    "$(convert "$d/favicon-512.png" -resize 64x64 png:- | base64 -w0)" > "$d/favicon.svg"
  rm "$d/favicon-512.png"
  echo "icons/$ip  ($rotulo${PERFIL:+, $PERFIL})"
done

# Jogos de IPs que a maquina nao tem mais.
for d in "$ICONES"/*/; do
  ip="$(basename "$d")"
  [[ "$ip" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || continue
  [[ " $IPS " == *" $ip "* ]] || rm -rf "$d"
done

printf '%s' "$ESTADO" > "$ICONES/.estado"

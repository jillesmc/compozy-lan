# shellcheck shell=bash disable=SC2034
# Funcoes compartilhadas pelos scripts. Use com: source "$AQUI/scripts/lib.sh"

# Interfaces por onde o celular chega, lidas do arquivo versionado `interfaces` na raiz: uma lista
# unica para todas as maquinas. Interface que nao existe na maquina nao tem IP e e' ignorada.
# Sem o arquivo: as interfaces Wi-Fi do nmcli.
# Pontual: COMPOZY_LAN_IFACES="enp3s0 wlo1" bash scripts/<script>.sh
ifaces_lan() {
  if [ -n "${COMPOZY_LAN_IFACES:-}" ]; then
    printf '%s\n' $COMPOZY_LAN_IFACES
  elif [ -f "$AQUI/interfaces" ]; then
    sed 's/#.*//' "$AQUI/interfaces" | tr -s ' \t' '\n' | grep -v '^$'
  else
    nmcli -t -f DEVICE,TYPE device 2>/dev/null | awk -F: '$2 == "wifi" {print $1}'
  fi
}

# IPv4 privados que essas interfaces tem AGORA, um por linha, ordenados.
# So faixa privada: e' o que a CA de servidor consegue assinar (nameConstraints).
ips_lan() {
  local i
  for i in $(ifaces_lan); do
    # Interface de outra maquina nao existe aqui; sem o `|| true`, pipefail derruba o chamador.
    ip -4 -o addr show dev "$i" 2>/dev/null | awk '{split($4, a, "/"); print a[1]}' || true
  done | { grep -E '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' || true; } | sort -u
}

# Config minima para `openssl req`: sem ela, o openssl.cnf do sistema injeta extensoes padrao
# que colidem com as de -addext.
OPENSSL_MIN=$'[req]\ndistinguished_name = dn\n[dn]\n'

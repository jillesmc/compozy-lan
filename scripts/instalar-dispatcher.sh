#!/usr/bin/env bash
# Gera o gancho do NetworkManager que chama scripts/emitir-servidor.sh quando uma interface ganha
# IP. Instalar exige sudo, entao este script so GERA o arquivo e mostra o comando.
#
# O gancho roda como root (o NetworkManager exige) e baixa para o dono deste repositorio antes de
# chamar o script: nada daqui roda como root.
#
#   bash scripts/instalar-dispatcher.sh
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
SCA="$AQUI/ca-servidor"
DONO="$(stat -c %U "$AQUI/scripts/emitir-servidor.sh")"
GANCHO="$SCA/90-compozy-lan"

[ -d "$SCA" ] || { echo "ERRO: CA de servidor nao existe. Rode scripts/criar-ca-servidor.sh."; exit 3; }

cat > "$GANCHO" <<EOF
#!/bin/sh
# compozy-lan: reemite o certificado do servidor quando uma interface ganha IP.
# Gerado por $AQUI/scripts/instalar-dispatcher.sh. Log: journalctl -t compozy-lan
case "\$2" in up|dhcp4-change) ;; *) exit 0 ;; esac
# Respostas do nginx (sport 443) pela tabela main, antes da regra fwmark 0x5 do Netskope, que
# jogaria no tunel sta0 a resposta de quem chegou pela LAN (README, "VPN corporativa").
ip rule show pref 0 | grep -q 'sport 443' || ip rule add pref 0 ipproto tcp sport 443 lookup main
runuser -u '$DONO' -- bash '$AQUI/scripts/emitir-servidor.sh' 2>&1 | logger -t compozy-lan
EOF

cat <<EOF
Gancho gerado em $GANCHO

Instale (o NetworkManager so executa arquivo de root, sem escrita para outros):

  sudo install -m 755 -o root -g root '$GANCHO' /etc/NetworkManager/dispatcher.d/90-compozy-lan

Conferir depois de trocar de rede ou subir o hotspot:

  journalctl -t compozy-lan -n 20
EOF

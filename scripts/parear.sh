#!/usr/bin/env bash
# Pareia um aparelho: emite o certificado de cliente dele e empacota num .p12.
#
# Sem este arquivo instalado, o aparelho nao completa nem o handshake TLS. Nao existe
# tela de login para tentar adivinhar.
#
#   bash scripts/parear.sh celular-jilles
#   bash scripts/parear.sh notebook-trabalho
set -euo pipefail

AQUI="$(cd "$(dirname "$0")/.." && pwd)"
CA="$AQUI/ca"
NOME="${1:-}"

# O openssl.cnf referencia $ENV::SAN na secao do servidor e o OpenSSL le o arquivo inteiro.
# Certificado de cliente nao usa SAN; isto so evita "variable has no value".
export SAN="${SAN:-DNS:nao-usado}"

[ -n "$NOME" ] || { echo "uso: bash $0 <nome-do-aparelho>    (ex: celular-jilles)"; exit 2; }
[ -f "$CA/ca.key" ] || { echo "ERRO: CA nao existe. Rode scripts/criar-ca.sh primeiro."; exit 3; }

case "$NOME" in
  *[!a-zA-Z0-9_-]*) echo "ERRO: use so letras, numeros, hifen e underline no nome."; exit 2 ;;
esac

DEST="$CA/clientes/$NOME"
if [ -f "$DEST.p12" ]; then
  echo "ERRO: $NOME ja foi pareado ($DEST.p12)."
  echo "Para trocar o aparelho: bash scripts/revogar.sh $NOME  e depois pareie de novo."
  exit 4
fi

# Senha do .p12. O Android pede na hora de importar. E' descartavel: protege so o arquivo
# em transito, nao o acesso depois de instalado.
SENHA="$(openssl rand -base64 12 | tr -d '/+=' | cut -c1-10)"

echo "=== emitindo certificado para '$NOME' ==="
openssl req -new -nodes -newkey rsa:2048 -sha256 \
  -config "$CA/openssl.cnf" -subj "/CN=$NOME" \
  -keyout "$DEST.key" -out "$DEST.csr" 2>/dev/null

openssl ca -batch -config "$CA/openssl.cnf" -extensions v3_cliente \
  -days 3650 -notext -in "$DEST.csr" -out "$DEST.crt"

# O Android importa PKCS#12. -legacy porque o keystore do Android nao le
# a cifra AES-256-CBC que o OpenSSL 3 usa por padrao.
openssl pkcs12 -export -legacy \
  -inkey "$DEST.key" -in "$DEST.crt" -certfile "$CA/ca.crt" \
  -name "Compozy ($NOME)" -passout "pass:$SENHA" -out "$DEST.p12"

rm -f "$DEST.csr"
chmod 600 "$DEST.key" "$DEST.p12"

cat <<EOF

Aparelho '$NOME' pareado.

  arquivo : $DEST.p12
  senha   : $SENHA        <- pedida na hora de importar, anote agora

NO ANDROID, e a ordem importa:

  1. $CA/ca.crt
     Configuracoes > Seguranca e privacidade > Mais config. de seguranca >
     Criptografia e credenciais > Instalar um certificado > **Certificado CA**

  2. $DEST.p12
     mesmo caminho, mas > **Certificado de usuario de VPN e app**
     (exige bloqueio de tela configurado no aparelho)

Depois abra https://$(openssl x509 -in "$CA/nginx/server.crt" -noout -subject | sed 's/.*CN *= *//') no **Chrome**.
Firefox e DuckDuckGo nao acessam o keystore do Android e nao vao funcionar.

Para tirar o acesso desse aparelho:  bash scripts/revogar.sh $NOME
EOF

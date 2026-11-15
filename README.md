# compozy-lan

Acesso ao CompozyOS pelo celular, **na rede local**, só para dispositivos pareados. Um único
certificado no celular abre o Compozy de mais de uma máquina, em qualquer Wi-Fi, sem reemitir nada
quando o IP muda.

O Compozy continua escutando em `127.0.0.1:2123`, sem nenhuma mudança. Quem escuta na LAN é um
nginx, e ele só responde para quem apresentar um certificado emitido aqui.

```
celular Android (1 .p12 + 1 CA de servidor)
   |   https://<IP que a Wi-Fi da máquina recebeu>
   v
ufw      443 só na Wi-Fi, só de faixa privada
   v
nginx    0.0.0.0:443    ssl_verify_client on
   v
Compozy  127.0.0.1:2123       (intacto)
```

## Por que certificado e não senha

Não existe tela de login para atacar. Sem o certificado, o nginx recusa antes de encaminhar
qualquer coisa para o Compozy. É isso que faz o papel de "pareamento de dispositivo".

**E o motivo de não ser Authelia ou passkey:** passkey precisa de domínio, a especificação do
WebAuthn proíbe IP. E a Authelia inteira precisa de domínio, porque o cookie de sessão dela usa o
atributo `domain`, que não aceita endereço IP. Sem domínio, as duas caem.

## Duas CAs, cada uma com um trabalho

| | CA de cliente (`ca/`) | CA de servidor (`ca-servidor/`) |
|---|---|---|
| assina | o certificado de cada aparelho (`.p12`) | o certificado do nginx |
| a chave fica | **só na máquina principal** | nas duas máquinas |
| no celular | nada (o `.p12` já carrega o necessário) | `ca.crt` como **Certificado CA**, uma vez |
| se a chave vazar | quem tiver emite acesso | só emite certificado para IP privado |

**Por que separar:** o certificado do servidor precisa ser reemitido sozinho a cada rede nova,
então a chave que o assina fica disponível sem interação, e nas duas máquinas. A chave que pareia
aparelhos não pode ter essa exposição.

**Por que a CA de servidor aceita qualquer IP privado:** o SAN de um certificado só aceita IP por
IP; não existe certificado de servidor "para uma faixa". O único lugar do X.509 que aceita faixa
é a extensão *Name Constraints* da CA. A CA de servidor é restrita a `10/8`, `172.16/12`,
`192.168/16` e loopback, e a máquina emite para si um certificado com o IP de agora, a cada rede.
O `testar.sh` prova a restrição (teste 7): um certificado para `8.8.8.8` assinado por ela é recusado.

## Várias redes, sem trocar nada

```
NetworkManager: interface ganhou IP (Wi-Fi nova, ou hotspot subiu)
   v
/etc/NetworkManager/dispatcher.d/90-compozy-lan   (roda como root, baixa para o seu usuário)
   v
scripts/emitir-servidor.sh   reemite o cert com os IPs da Wi-Fi agora, e dá reload no nginx
```

Leva menos de um segundo. Se os IPs não mudaram, não faz nada. No celular, abra o IP que a
máquina recebeu: em casa o do roteador, no hotspot sempre `https://10.42.0.1`.

O hotspot (`jilles-hotspot`, `ipv4.method shared`) usa a mesma `wlp4s0` em modo AP, então já está
coberto. O cabo fica de fora de propósito: na máquina da empresa ele é a rede corporativa.

As interfaces vêm do arquivo versionado [`interfaces`](interfaces), uma lista única para as duas
máquinas: cada uma usa as que existem nela e ignora as outras. Hoje: `wlp4s0` (empresa) e
`enp131s0` + `wlan0` (pessoal, onde o celular também chega pelo cabo). Interface nova = incluir lá,
rodar `bash scripts/emitir-servidor.sh` e liberar a interface no `ufw` da máquina dela.

## Instalar na máquina principal

O repositório traz só o gerador. As CAs e os certificados são criados localmente e nunca entram
no git.

```bash
echo trabalho > perfil               # ou pessoal: a badge do ícone (seção "Ícones")
bash scripts/criar-ca.sh             # CA de cliente (pareamento)
bash scripts/criar-ca-servidor.sh    # CA de servidor + primeiro certificado do nginx
bash scripts/instalar-dispatcher.sh  # gera o gancho e mostra o `sudo install` para rodar
docker compose up -d
bash scripts/parear.sh <aparelho>
```

E as regras de firewall (seção abaixo).

## Duas máquinas

A segunda máquina **valida** aparelhos, mas não pareia. Ela recebe da principal:

```bash
# na secundária, dentro do compozy-lan clonado
mkdir -p ca/nginx
scp principal:<compozy-lan>/ca/nginx/ca.crt  ca/nginx/ca.crt     # valida o .p12
scp principal:<compozy-lan>/ca/nginx/crl.pem ca/nginx/crl.pem    # revogações
scp -r principal:<compozy-lan>/ca-servidor .                     # emite o próprio cert
chmod 700 ca-servidor && chmod 600 ca-servidor/ca.key

echo pessoal > perfil                 # a badge do ícone desta máquina
bash scripts/emitir-servidor.sh --forcar
bash scripts/instalar-dispatcher.sh   # e rode o `sudo install` que ele mostrar
docker compose up -d
```

Não rode `criar-ca.sh` lá: uma CA de cliente nova faria o celular parar de entrar (o script
recusa se já existir `ca/nginx/ca.crt`). Parear e revogar só na principal; depois de revogar,
copie a `crl.pem` nova para a secundária e dê `docker exec compozy-lan nginx -s reload`.

## Uso

```bash
bash scripts/parear.sh compozy           # libera um aparelho, gera o .p12 e a senha
bash scripts/revogar.sh celular-antigo   # tira o acesso, vale na hora (copie a CRL para a outra)
bash scripts/emitir-servidor.sh          # na mão; normalmente quem chama é o NetworkManager
bash scripts/testar.sh                   # confere tudo, no IP que estiver ativo agora
journalctl -t compozy-lan -n 20          # o que o gancho do NetworkManager fez
```

Subir e derrubar:

```bash
docker compose up -d
docker compose down
```

## Instalar em um Android

**São dois arquivos, em dois lugares diferentes. Trocar os dois é o erro mais comum.**

| arquivo | onde | para quê |
|---|---|---|
| `ca-servidor/ca.crt` | Instalar um certificado > **Certificado CA** | o celular confiar no servidor, em qualquer IP privado |
| `ca/clientes/<nome>.p12` | Instalar um certificado > **Certificado de usuário de VPN e app** | **o pareamento** |

Caminho no aparelho: **Configurações > Segurança e privacidade > Mais config. de segurança >
Criptografia e credenciais > Instalar um certificado**.

Três coisas que valem saber antes:

- desde o Android 11, esse botão em Configurações é o **único** caminho. Nenhum app pode pedir
- **use o Chrome.** Firefox e DuckDuckGo baixam o certificado mas não acessam o keystore do Android
- instalar o `.p12` **exige bloqueio de tela** configurado no aparelho

Quem instalou antes da CA de servidor tem a antiga `Compozy LAN CA` em **Credenciais confiáveis >
Usuário**. Ela pode ser removida: o servidor não usa mais, e ela não tem restrição de faixa. O
`.p12` continua valendo.

## Ícones: qual máquina, qual rede

O nginx troca favicons e ícones do PWA por versões com duas badges:

- **perfil**, no topo à direita: maleta (`trabalho`) ou casa (`pessoal`). Vem do arquivo local
  `perfil`, fora do git (sem ele, não aparece badge de perfil). Para sobrepor pontualmente, use
  `COMPOZY_LAN_PERFIL`
- **IP**, na faixa de baixo: primeiro e último octeto do IP aberto no celular (`192..173`)

Cada IP é uma origem, então vira um webapp separado no Android, cada um com seu ícone. O
`gerar-icones.sh` gera um jogo por IP em `icons/<ip>/`, chamado pelo `emitir-servidor.sh` a cada
rede, e o nginx escolhe pelo Host. Para host sem jogo, ele serve `icons/base/`, os originais em
cache. Trocou o `perfil` ou o Compozy mudou os ícones? Rode `bash scripts/gerar-icones.sh --forcar`.
Um webapp já instalado só troca de ícone quando o Chrome atualiza o WebAPK (pode levar dias);
para trocar na hora, reinstale.

## Firewall

O nginx escuta em `0.0.0.0`, o que inclui o cabo, a VPN corporativa (`sta0`) e as bridges do
Docker. **Quem fecha essas é o `ufw`**, com a política padrão `deny (incoming)` e a porta liberada
só nas interfaces de `interfaces` que existem na máquina, só de faixa privada (`network_mode: host`
passa pela chain INPUT, então o `ufw` vale). Rode em cada máquina; as interfaces que não existem
nela são puladas:

```bash
sudo ufw status verbose | grep Default    # tem que mostrar deny (incoming)
for i in $(sed 's/#.*//' interfaces); do
  ip link show "$i" >/dev/null 2>&1 || continue
  for faixa in 192.168.0.0/16 172.16.0.0/12 10.0.0.0/8; do
    sudo ufw allow in on "$i" from "$faixa" to any port 443 proto tcp
  done
done
```

`ufw allow 443` sozinho abriria a porta em todas as interfaces, para qualquer origem.

## VPN corporativa

O Netskope Private Access (NPA, túnel `sta0`) marca com `fwmark 0x5`, na chain `mangle OUTPUT`
(`iptables -t mangle -S`, comentário `npa`), o que vai para as faixas de aplicação privada, e uma
`ip rule` de prioridade 1 manda o marcado para a tabela 9, que é o túnel. Várias faixas do escritório
(`10.100.0.0/23`, `10.100.180.0/22`, ...) estão lá para QUALQUER porta de destino. Isso pega também
a RESPOSTA do nginx, cujo destino é a porta alta do celular: o SYN chega pelo cabo, o SYN-ACK sai por
`sta0` e o handshake nunca fecha (`ss` mostra `SYN-RECV`; `tcpdump -ni any` mostra `enx… In` e
`sta0 Out`). Não é por ser HTTPS: a regra web do Netskope casa só `dport 80,443`, e a resposta do
nginx tem a 443 como origem. Faixas cadastradas só para algumas portas (ex.: `10.101.0.0/16`) não
são afetadas.

O gancho do NetworkManager põe, antes da regra do Netskope:

```bash
ip rule add pref 0 ipproto tcp sport 443 lookup main
```

Só casa pacote saindo da porta 443 LOCAL, isto é, resposta do nginx. Conexão de saída (navegador,
apps) tem a 443 como destino, então continua no túnel. Conferir: `ip rule show pref 0`.

## Arquivos

| | |
|---|---|
| `ca/ca.key` | **o direito de parear.** `chmod 600`, só na principal, nunca vai para o celular |
| `ca/clientes/` | um certificado por aparelho pareado. O `teste` é usado pelo `testar.sh` |
| `ca/nginx/` | a **única** pasta montada no container: cert do servidor, `ca.crt` de cliente e a CRL |
| `ca-servidor/ca.key` | assina o cert do servidor. Nas duas máquinas, restrita a IP privado |
| `ca-servidor/ca.crt` | vai para o celular como Certificado CA |
| `ca-servidor/90-compozy-lan` | o gancho gerado por `instalar-dispatcher.sh`, antes do `sudo install` |

| `perfil` | `trabalho` ou `pessoal`: a badge do ícone desta máquina |
| `icons/` | ícones gerados por `gerar-icones.sh`: `base/` (originais) e um jogo por IP |

`ca/`, `ca-servidor/`, `perfil` e `icons/` estão no `.gitignore`.

## Detalhes que não são preferência, são necessidade

**`Host` e `Origin` são reescritos para `localhost:2123`, e `X-Forwarded-Proto` não é enviado.**
Mexer em Host ou Origin isoladamente traz de volta o `403 {"error":"origin not allowed"}`, cujo
sintoma é **tela branca no celular**: o `index.html` passa e todo `/assets/*.js` falha.

A causa está em `requestTargetCompatible()` (`internal/api/httpapi/middleware.go`). O listener
local tem proteção anti-DNS-rebinding e exige que o `Host` da requisição seja loopback, porque
`http.host` vale `localhost`. O modo que aceita proxy existe, mas só nos listeners de gateway
(`allowForwardedTarget`), e gateway exige a extensão Tailscale. Não há knob de proxy confiável.

Reescrever **os dois** também satisfaz o websocket do terminal, que compara
`Origin.Host == request.Host` (`terminalOriginAllowed`, em `internal/api/core/terminal_ws.go`).

`X-Forwarded-Proto`: `requestSchemeForTarget()` só lê esse header em listener de gateway, então
hoje ele seria ignorado. Fica de fora para que uma mudança futura no Compozy não troque o esquema
para `https` e deixe o `Origin` `http` sem casar.

A proteção dispensada assume que qualquer um alcança a porta. Aqui não alcança: sem certificado de
cliente não se chega no nginx, e o Compozy segue em `127.0.0.1:2123`.

**`network_mode: host`.** O Compozy escuta em `127.0.0.1`. Um container em bridge chegaria pelo
gateway `172.x`, onde ele não responde.

**`listen 443` em todas as interfaces.** É o que deixa qualquer IP novo funcionar sem recriar o
container. O preço é depender do `ufw` para fechar o resto (seção Firewall).

**`proxy_read_timeout 3600s` e `proxy_buffering off`.** A UI vive de streaming de eventos e o
default de 60s cortaria a conexão no meio de um agente trabalhando.

## Sobre a resposta do teste 4

Sem certificado, a resposta é **HTTP 400**, não uma queda de handshake. É o comportamento do
TLS 1.3: o handshake completa e o nginx recusa logo depois, antes de encaminhar qualquer coisa.
O acesso é negado do mesmo jeito; nada chega ao Compozy.

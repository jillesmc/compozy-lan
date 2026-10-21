# compozy-lan

Acesso ao CompozyOS pelo celular, **na rede local**, só para dispositivos pareados.

O Compozy continua escutando em `127.0.0.1:2123`, sem nenhuma mudança. Quem escuta na LAN é um
nginx, e ele só responde para quem apresentar um certificado emitido aqui.

```
celular Android (certificado no keychain)
   |   https://192.168.0.173
   v
nginx   192.168.0.173:443    ssl_verify_client on
   v
Compozy 127.0.0.1:2123       (intacto)
```

## Por que certificado e não senha

Não existe tela de login para atacar. Sem o certificado, o nginx recusa antes de encaminhar
qualquer coisa para o Compozy. É isso que faz o papel de "pareamento de dispositivo".

**E o motivo de não ser Authelia ou passkey:** passkey precisa de domínio, a especificação do
WebAuthn proíbe IP. E a Authelia inteira precisa de domínio, porque o cookie de sessão dela usa o
atributo `domain`, que não aceita endereço IP. Sem domínio, as duas caem.

## Instalar numa máquina nova

O repositório traz só o gerador. A CA, os certificados e o `.env` são criados localmente e nunca
entram no git.

```bash
bash scripts/criar-ca.sh [ip]     # gera ca/openssl.cnf a partir do template, a CA e o cert do servidor
sudo ufw allow from <subrede>/24 to any port 443 proto tcp
docker compose up -d
bash scripts/parear.sh <aparelho>
```

Cada máquina tem a sua CA. Não copie `ca/` de outra: a `ca.key` é o direito de parear.

## Uso

```bash
bash scripts/parear.sh celular-jilles    # libera um aparelho, gera o .p12 e a senha
bash scripts/revogar.sh celular-antigo   # tira o acesso, vale na hora
bash scripts/novo-ip.sh 10.42.0.1 192.168.0.173   # IPs de todas as redes onde a máquina fica
bash scripts/testar.sh                   # confere tudo, no IP que estiver ativo agora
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
| `ca/ca.crt` | Instalar um certificado > **Certificado CA** | o celular confiar no servidor |
| `ca/clientes/<nome>.p12` | Instalar um certificado > **Certificado de usuário de VPN e app** | **o pareamento** |

Caminho no aparelho: **Configurações > Segurança e privacidade > Mais config. de segurança >
Criptografia e credenciais > Instalar um certificado**.

Três coisas que valem saber antes:

- desde o Android 11, esse botão em Configurações é o **único** caminho. Nenhum app pode pedir
- **use o Chrome.** Firefox e DuckDuckGo baixam o certificado mas não acessam o keystore do Android
- instalar o `.p12` **exige bloqueio de tela** configurado no aparelho

## Várias redes, sem trocar nada

O certificado do servidor carrega os IPs no SAN, e o nginx escuta em cada IP explicitamente.
Passe **todos** os IPs das redes onde a máquina costuma estar, uma vez só:

```bash
bash scripts/novo-ip.sh 10.42.0.1 192.168.0.173    # hotspot do trabalho + Wi-Fi de casa
```

A partir daí, trocar de rede não exige nada. O celular abre o IP da rede em que estiver.

**Pré-requisito no host, uma vez:** o nginx precisa escutar num IP que não existe naquele momento
(em casa o IP do hotspot não existe, e vice-versa). O Linux só permite isso com:

```bash
echo 'net.ipv4.ip_nonlocal_bind = 1' | sudo tee /etc/sysctl.d/60-compozy-lan.conf
sudo sysctl -p /etc/sysctl.d/60-compozy-lan.conf
```

Sem isso, o nginx falha com `bind() ... (99: Address not available)` e fica reiniciando até
todos os IPs existirem. Com um IP só, o sysctl não é necessário.

**O certificado do celular não muda.** O pareamento é permanente, só os endereços se movem.
Para incluir uma rede nova, rode o `novo-ip.sh` de novo com a lista completa. Vale reservar o IP
por MAC no roteador, para o IP de cada rede não mudar.

## Firewall

O `ufw` está ativo, então a porta precisa de uma regra **por rede**. Sem ela nada funciona e
parece que o projeto quebrou:

```bash
sudo ufw allow from 10.42.0.0/24 to any port 443 proto tcp     # hotspot
sudo ufw allow from 192.168.0.0/24 to any port 443 proto tcp   # casa
```

A faixa importa. `ufw allow 443` sozinho abriria para qualquer origem que chegue na interface.

## Arquivos

| | |
|---|---|
| `ca/ca.key` | **o direito de parear.** `chmod 600`, nunca sai desta máquina, nunca vai para o celular |
| `ca/ca.crt` | a âncora de confiança. Esta sim vai para o celular |
| `ca/nginx/` | a **única** pasta montada no container: cert do servidor, `ca.crt` e a CRL |
| `ca/clientes/` | um certificado por aparelho pareado |
| `.env` | `IP_LAN` (lista de IPs) e `LISTEN` (as diretivas do nginx), escritos pelo `novo-ip.sh` |

`ca/` inteiro e `.env` estão no `.gitignore`.

## Detalhes que não são preferência, são necessidade

**`Host` e `Origin` são reescritos para `localhost:2123`, e `X-Forwarded-Proto` não é enviado.**
Os três andam juntos; mexer em um só traz de volta o `403 {"error":"origin not allowed"}`, cujo
sintoma é **tela branca no celular**: o `index.html` passa e todo `/assets/*.js` falha.

A causa está em `internal/api/httpapi/middleware.go:183-195`. O listener local tem proteção
anti-DNS-rebinding e exige que o `Host` da requisição seja loopback, porque `http.host` vale
`localhost`. O modo que aceita proxy existe, mas só nos listeners de gateway
(`server_setup.go:127`), e gateway exige a extensão Tailscale. Não há knob de proxy confiável.

Reescrever **os dois** também satisfaz o websocket do terminal, que compara
`Origin.Host == request.Host` (`internal/api/core/terminal_ws.go:186-196`).

E `X-Forwarded-Proto` fica de fora porque `requestScheme()` (`middleware.go:217-231`) prefere esse
header: mandando `https`, o `Origin` `http` deixaria de casar.

A proteção dispensada assume que qualquer um alcança a porta. Aqui não alcança: sem certificado de
cliente não se chega no nginx, e o Compozy segue em `127.0.0.1:2123`.

**`network_mode: host`.** O Compozy escuta em `127.0.0.1`. Um container em bridge chegaria pelo
gateway `172.x`, onde ele não responde.

**`listen` no IP, nunca em `0.0.0.0`.** Esta máquina tem cinco interfaces, quatro delas de Docker
e de VM.

**`proxy_read_timeout 3600s` e `proxy_buffering off`.** A UI vive de streaming de eventos e o
default de 60s cortaria a conexão no meio de um agente trabalhando.

## Sobre a resposta do teste 4

Sem certificado, a resposta é **HTTP 400**, não uma queda de handshake. É o comportamento do
TLS 1.3: o handshake completa e o nginx recusa logo depois, antes de encaminhar qualquer coisa.
O acesso é negado do mesmo jeito; nada chega ao Compozy.

# RPKI — instalação e acesso (Routinator + Krill)

Passo a passo operacional para instalar, expor e verificar os módulos RPKI
deste repositório em Debian 13 (trixie). Para variáveis e visão geral, veja
`README.pt-BR.md` (seção **RPKI**).

- **Routinator** — validador (relying party): RTR `3323/tcp`, HTTP/UI `8323/tcp`.
- **Krill** — Certificate Authority: UI/API HTTPS `3000/tcp` + socket Unix.

A partir do commit `888becf`, os dois módulos instalam **acessíveis pelo IP da
interface** (`0.0.0.0`). O diálogo pergunta se você quer **restringir ao
localhost**; o padrão é **Não**.

## 0. Pré-requisitos

- Debian 13 (trixie), acesso root.
- Clone em `/root/Setup_Server`.
- ROV no FRR: rode antes o módulo **DNS RECURSIVO** (instala o FRR e o
  `frr-rpki-rtrlib`).
- Descubra o IP da interface:

```bash
ip -4 -o addr show scope global
```

## 1. Atualizar

```bash
cd /root/Setup_Server
git pull
git log --oneline -1      # 888becf ou mais recente
```

## 2. Routinator (validador)

### Instalar pelo menu

`bash setup_server.sh` → `SERVICOS` → marcar `RPKI VALIDADOR`.

1. **“Restringir o Routinator ao localhost?”** → **Não**.
2. Confirme os parâmetros (devem aparecer `0.0.0.0`):

   ```
   RTR : 0.0.0.0:3323,[::1]:3323
   HTTP: 0.0.0.0:8323,[::1]:8323
   ```

3. Se perguntar do **ROV no FRR** (`RPKI_FRR_ROV=ask`): **Sim** insere o cache
   `rpki` e o route-map `RPKI-ROV-IN` entre os marcadores do `frr.conf`. A
   aplicação nos vizinhos BGP é manual.

### Instalar direto

```bash
bash scripts/services/rpki-validador.sh
# não interativo (já assume 0.0.0.0):
RPKI_YES=1 bash scripts/services/rpki-validador.sh
# restringir ao localhost:
RPKI_BIND_ALL=0 bash scripts/services/rpki-validador.sh
```

### Verificar

```bash
systemctl status routinator --no-pager
ss -tlnp | grep -E ':(8323|3323)\b'
curl -s http://<ip-da-interface>:8323/status
curl -s 'http://<ip-da-interface>:8323/validity?asn=267456&prefix=181.191.243.0/24'
journalctl -u routinator -f
```

- UI/status: `http://<ip-da-interface>:8323/`
- Saídas VRP: `/json`, `/csv`, `/metrics`, `/log`
- A primeira validação leva alguns minutos (saída 443/873).

### ROV no FRR

```bash
grep -n -A6 'RPKI ROV START' /etc/frr/frr.conf
```

Aplicar o route-map nos vizinhos (exemplo — ajuste AS e vizinhos):

```bash
vtysh -c 'configure terminal' -c 'router bgp 267456' \
  -c 'neighbor 181.191.243.197 route-map RPKI-ROV-IN in' \
  -c 'neighbor 2804:41c8:8000::25 route-map RPKI-ROV-IN in' \
  -c 'end' -c 'write memory'
vtysh -c 'show bgp ipv4 unicast neighbors 181.191.243.197' | grep -i rpki
```

## 3. Krill (CA)

### Instalar pelo menu

`SERVICOS` → `RPKI CA`.

1. **Handle da CA** (ex.: `isp-ca`).
2. **“Restringir a UI/API do Krill ao localhost?”** → **Não**.
3. Confirmação → **Sim**.

### Instalar direto

```bash
KRILL_CA_HANDLE=isp-ca bash scripts/services/rpki-ca.sh
# não interativo:
KRILL_YES=1 KRILL_CA_HANDLE=isp-ca bash scripts/services/rpki-ca.sh
# restringir ao localhost:
KRILL_IP=127.0.0.1 bash scripts/services/rpki-ca.sh
```

### Verificar

```bash
systemctl status krill --no-pager
ss -tlnp | grep ':3000\b'
grep -E '^(ip|service_uri|https_mode)' /etc/krill.conf
TOKEN=$(cat /root/krill_token.txt)
curl -k -H "Authorization: Bearer $TOKEN" https://<ip-da-interface>:3000/api/v1/status
```

No navegador: `https://<ip-da-interface>:3000/` — aceite o certificado
autoassinado e entre com o token de `/root/krill_token.txt`. O
`service_uri` acompanha o IP quando você não define um FQDN.

Arquivos gerados:

| Arquivo | Conteúdo |
|---|---|
| `/etc/krill.conf` | configuração (ip, port, token, socket, storage) |
| `/root/krill_token.txt` | token admin (preservado entre execuções) |
| `/root/krill_credenciais.txt` | resumo: URL, token, handle, comandos (chmod 600) |
| `/root/rpki-ca/child-request.xml` | Child Request para o parent (NIC.br) |
| `/root/rpki-ca/publisher-request.xml` | Publisher Request (RFC 8183) |
| `/root/rpki-ca/LEIA-ME.md` | fluxo RFC 8183 completo |

### Fluxo RFC 8183 (operacional, não automatizado)

1. Envie `child-request.xml` ao NIC.br (portal/chamado), informando ASN e
   prefixos a ROAar.
2. Salve as respostas em `/root/rpki-ca/` e importe:

```bash
krillc parents add --ca isp-ca --parent nicbr \
  --response /root/rpki-ca/parent-response.xml
krillc repo configure --ca isp-ca \
  --response /root/rpki-ca/publisher-response.xml
krillc parents statuses --ca isp-ca
krillc roas update --add '181.191.240.0/22 => 267456' --ca isp-ca
```

## 4. Firewall

O repositório não gerencia firewall. Exemplos (ajuste a origem):

```bash
# UI do Routinator e UI/API do Krill
nft add rule inet filter input ip saddr <origem> tcp dport { 8323, 3000 } accept

# RTR apenas se um roteador externo for consumir
nft add rule inet filter input ip saddr <ip-do-roteador> tcp dport 3323 accept
```

## 5. Problemas comuns

| Sintoma | Correção |
|---|---|
| Confirmação mostra `127.0.0.1` | Respondido **Sim** em “Restringir ao localhost?” ou config antiga. Reexecute e responda **Não**, ou use `RPKI_BIND_ALL=1`/`KRILL_IP=0.0.0.0`. |
| `ss` só mostra `127.0.0.1` | Reexecute o módulo após `git pull`. |
| `Entrada malformada ... ([option] not assignment)` | `rm -f /etc/apt/sources.list.d/nlnetlabs.list` e reexecute. |
| Krill não abre | Firewall na 3000 ou `KRILL_IP` local; veja `journalctl -u krill -n 50`. |
| Aviso de certificado no Krill | Esperado (autoassinado): “Avançado → Continuar”. |
| Acesso por IPv6 | `KRILL_IP=::` e `RPKI_RTR_LISTEN='[::]:3323' RPKI_HTTP_LISTEN='[::]:8323'`. Não combine `0.0.0.0` com `::` no Krill. |
| `Instalacao cancelada` | Não/ESC na confirmação; nada foi alterado. |

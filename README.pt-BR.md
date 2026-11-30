<div align="center">

# ⚙️ Setup Server

**Automação de provisionamento e infraestrutura para servidores ISP.**

![Debian](https://img.shields.io/badge/Debian-13%20Trixie-A81D33?style=for-the-badge&logo=debian&logoColor=white)
![Bash](https://img.shields.io/badge/Bash-5.x-4EAA25?style=for-the-badge&logo=gnu-bash&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Linux-333333?style=for-the-badge&logo=linux&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-2F80ED?style=for-the-badge)

[![Typing SVG](https://readme-typing-svg.demolab.com?font=Fira+Code&size=20&pause=1000&color=4EAA25&center=true&vCenter=true&width=650&lines=Provisione+servidores+ISP+em+minutos;DNS+%C2%B7+Monitoramento+%C2%B7+FTP+%C2%B7+Hardening+SSH;Um+comando.+Zero+repeti%C3%A7%C3%A3o.)](https://git.io/typing-svg)

![GitHub last commit](https://img.shields.io/github/last-commit/Glledson/Setup_Server?style=flat-square&color=orange)
![GitHub issues](https://img.shields.io/github/issues/Glledson/Setup_Server?style=flat-square&color=red)
![Maintained](https://img.shields.io/badge/Maintained%3F-yes-brightgreen?style=flat-square)

*Transforme uma instalação nova do Debian 13 em um servidor ISP endurecido, monitorado e pronto para produção — com um comando.*

[**Instalação**](#-instalação) · [**Serviços**](#-catálogo-de-serviços) · [**Arquitetura**](#-arquitetura) · [**Contribuição**](#-contribuição)

🌐 [**English (EN)**](README.md) · [**Português (PT-BR)**](README.pt-BR.md)

</div>

---

## 🚀 Resumo

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Glledson/Setup_Server/main/install.sh)"
```

Execute como `root` em um Debian 13 limpo, escolha o que precisar no menu interativo e receba um servidor endurecido e monitorado. Detalhes abaixo. ⬇️

---

## 📋 Sumário

| | | |
|---|---|---|
| [🔎 Visão Geral](#-visão-geral) | [🏗️ Arquitetura](#-arquitetura) | [🔄 Fluxo de Provisionamento](#-fluxo-de-provisionamento) |
| [✨ Funcionalidades](#-funcionalidades) | [🧩 Catálogo de Serviços](#-catálogo-de-serviços) | [🖥️ Interface Interativa](#-interface-interativa) |
| [📦 Instalação](#-instalação) | [⚙️ Configuração](#%EF%B8%8F-configuração) | [🧩 Adicionar um Serviço](#-adicionar-um-serviço) |
| [📝 Logs](#-logs) | [✅ Requisitos](#-requisitos) | [⚠️ Considerações Operacionais](#-considerações-operacionais) |
| [🧭 Princípios de Design](#-princípios-de-design) | [🗺️ Roadmap](#-roadmap) | [🤝 Contribuição](#-contribuição) |
| [🔒 Segurança](#-segurança) | [📄 Licença](#-licença) | |

---

## 🔎 Visão Geral

Implantar um servidor de produção vai além de instalar um SO. Este projeto automatiza as partes repetitivas desse processo:

✅ Configuração de repositórios e atualizações (Trixie)
✅ Instalação de pacotes essenciais
✅ Endurecimento (hardening) do SSH, banners e gerenciamento de chaves
✅ Customização do ambiente administrativo (vim, bash, aliases)
✅ Monitoramento com Zabbix + Grafana
✅ Infraestrutura DNS recursivo com Unbound + FRR (BGP)
✅ Zonas de DNS reverso com BIND9 (blocos IPv4 alinhados + IPv6 /32)
✅ Servidor FTP com Pure-FTPd + MariaDB

Fazer isso manualmente em dezenas de servidores não escala — **o Setup Server transforma isso em um fluxo repetível, de um comando.**

> O objetivo não é substituir o julgamento do administrador — é automatizar as partes repetitivas e bem definidas para que os engenheiros foquem nas decisões que realmente importam.

---

## 🏗️ Arquitetura

<details>
<summary><b>Clique para expandir a árvore de diretórios</b></summary>

```text
Setup_Server/
│
├── .github/workflows/
│   └── lint.yml
│
├── config/
│   ├── issue.net
│   ├── sources.list.trixie
│   └── vimrc
│
├── lib/
│   ├── common.sh
│   └── ssh_utils.sh
│
├── scripts/
│   ├── 01-base-system.sh
│   ├── 02-ssh-security.sh
│   │
│   └── services/
│       ├── dns-recursivo.sh
│       ├── dns-reverso.sh
│       ├── ftp.sh
│       └── monitoring.sh
│
├── .shellcheckrc
├── LICENSE
├── README.md
├── README.pt-BR.md
├── install.sh
└── setup_server.sh
```

</details>

| Caminho | Finalidade |
|---|---|
| 📁 `config/` | Templates de configuração e arquivos do sistema |
| 📁 `lib/` | Funções Bash reutilizáveis entre os módulos |
| 📁 `scripts/` | Estágios numerados de preparação do sistema |
| 📁 `scripts/services/` | Um script isolado por serviço |
| 🎛️ `setup_server.sh` | Orquestrador interativo baseado em `dialog` |
| 🥾 `install.sh` | Script de bootstrap (one-liner) |

O orquestrador carrega (`source`) os módulos de `lib/` e os estágios numerados de `scripts/`, mantendo apenas a lógica de menu e despacho de serviços. Cada serviço é um script standalone em `scripts/services/`, executado como subprocesso.

---

## 🔄 Fluxo de Provisionamento

```text
                     Instalação do Debian
                             │
                             ▼
                  ┌─────────────────────┐
                  │    Setup Server     │
                  └──────────┬──────────┘
                             │
           ┌─────────────────┼─────────────────┐
           │                 │                 │
           ▼                 ▼                 ▼
      Preparação        Segurança de      Configuração
      do Sistema         Acesso              do
      (01-base)          (02-ssh)          Ambiente
           │                 │
           └────────┬────────┘
                    ▼
          Provisionamento de Serviços
                    │
        ┌───────────┬───────────┬───────────┐
        ▼           ▼           ▼           ▼
   Monitoramento  DNS Recursivo  DNS Reverso   FTP
   Zabbix+Graf    Unbound+FRR    BIND9 zones  Pure-FTPd
                     │
                     ▼
          Servidor em Produção
```

O administrador sempre mantém o controle sobre quais componentes entram em cada servidor.

---

## ✨ Funcionalidades

### 🖥️ Preparação do Sistema
Configuração de APT para Debian 13 (Trixie) · atualização completa · utilitários administrativos · configuração do Vim · customização do shell root — uma base consistente em todos os servidores.

### 🔐 Configuração SSH
| Configuração | Valor |
|---|---|
| Protocolo | Apenas SSH 2 |
| Login root | `PermitRootLogin prohibit-password` |
| Porta personalizada | Perguntada interativamente (padrão `SSH_PORT` = **`29019`**, faixa 1-65535) |
| Banner do Debian | Desabilitado |
| Banner pré-autenticação | Habilitado |
| Validação | `sshd -t` antes de cada reinício |

> ⚠️ **Atenção:** confirme que a nova porta SSH está liberada no firewall *antes* de aplicar isso remotamente — ninguém quer ficar trancado para fora de um servidor a quilômetros de distância.
>
> 💬 Ao selecionar **SSH** no menu, um dialog pergunta a porta (1-65535), pré-preenchido com `SSH_PORT`. Cancelar mantém o valor atual.

### 🛠️ Ambiente Administrativo
`fzf` · `grc` · `bash-completion` · saída colorida · aliases customizados de `ls`/rede · prompt padronizado.

### 🔑 Gerenciamento de Chaves SSH
Adiciona sua chave pública em `/root/.ssh/authorized_keys` com as permissões corretas. A chave pode ser informada de forma interativa ou via variável de ambiente `SSH_PUB_KEY`.

> 🔒 **Nota de segurança:** nenhuma chave está embutida no repositório. Sempre revise e rotacione as chaves conforme a política da sua organização.

### 🪧 Banners de Login
- **Pré-autenticação:** `/etc/issue.net` exibe o aviso de acesso antes do login.
- **Pós-autenticação:** script dinâmico usa o hostname como título da caixa e imprime IP local, data/hora e o aviso de acesso a cada login.

---

## 🧩 Catálogo de Serviços

| Serviço | Script | Tecnologia / Finalidade |
|---|---|---|
| 📊 Monitoramento | `scripts/services/monitoring.sh` | Zabbix (server + Agent 2) + Grafana |
| 🌐 DNS Recursivo | `scripts/services/dns-recursivo.sh` | Unbound + FRR (BGP) |
| 🔎 DNS Reverso | `scripts/services/dns-reverso.sh` | Zonas reversas BIND9 (blocos IPv4 CIDR alinhados + IPv6 /32) |
| 🗂️ FTP | `scripts/services/ftp.sh` | Pure-FTPd com backend MariaDB |

Modular por design — basta adicionar um script standalone em `scripts/services/` e registrá-lo no menu do `setup_server.sh`.

---

## 🖥️ Interface Interativa

```text
SETUP :: Setup do servidor

  PREPARAR   Sources, upgrade, pacotes e ambiente
  SSH        Porta, chave e banners
  SERVICOS   Zabbix, DNS recursivo/reverso e FTP
  LIMPEZA    Remover temporários
  SAIR       Encerrar
```

Cada categoria abre um submenu com as opções granulares:

```text
PREPARAR > SOURCES / UPDATE / PACOTES / BASHCOMP / VIM / BASHRC
SSH      > SSH / SSHKEY / BANNERPRE / BANNERPOS
SERVICOS > MONITORAMENTO / DNS RECURSIVO / DNS REVERSO / FTP
```

O `DNS REVERSO` usa os mesmos prompts de ASN, domínio, bloco e IPv6 do script standalone.

Uma ferramenta, vários papéis de servidor:

```text
🌐 Servidor DNS       🔎 DNS Reverso          📊 Servidor de Monitoramento   🗂️ Servidor FTP
└── DNS Recursivo     └── Zonas BIND9        └── Zabbix + Grafana          └── Pure-FTPd + MariaDB
    (Unbound + FRR)
```

---

## 📦 Instalação

**⚡ One-liner** (Debian limpo, execute como `root`):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Glledson/Setup_Server/main/install.sh)"
```

> O bootstrap instala o `dialog` e o usa nas telas de status e erro. Sem TTY interativo (por exemplo, entrada via pipe), ele volta para saída em texto. Ele clona o repositório em `/root/Setup_Server` e remove o diretório ao final.

**🔧 Manual:**

```bash
git clone https://github.com/Glledson/Setup_Server.git
cd Setup_Server
chmod +x setup_server.sh
./setup_server.sh
```

---

## ⚙️ Configuração

O comportamento pode ser ajustado por variáveis de ambiente, sem editar os scripts:

| Variável | Padrão | Usado por | Finalidade |
|---|---|---|---|
| `LOG_FILE` | `/var/log/setup.log` | Todos os módulos, exceto `dns-recursivo.sh` | Log principal; o DNS recursivo fixa `/var/log/setup_trixie_<timestamp>.log` |
| `APT_LOG` | `/tmp/setup-apt.log` | Preparação | Saída temporária do APT |
| `BACKUP_DIR` | `/root/setup_backup_<timestamp>` | Todos os módulos, exceto `dns-recursivo.sh` | Diretório de backup; o DNS reverso salva `named.conf.local.bak` aqui; o recursivo usa seu próprio diretório com timestamp |
| `SSH_PUB_KEY` | *(prompt interativo)* | Chave SSH | Chave pública adicionada em `/root/.ssh/authorized_keys` |
| `SSH_PORT` | `29019` | Config. SSH | Valor padrão pré-preenchido no prompt da porta |
| `DB_PASS` | *(obrigatório)* | Monitoramento / FTP | Senha do usuário de banco do serviço (`zabbix` / `pureftpd`) |
| `DB_ROOT_PASS` | *(vazio = socket)* | Monitoramento / FTP | Senha do root do MariaDB, apenas se ele não usar autenticação por socket |
| `DB_NAME` | `pureftpd` | FTP | Nome do banco do Pure-FTPd |
| `DB_USER` | `pureftpd` | FTP | Usuário do banco do Pure-FTPd |
| `FTP_PASS` | *(gerada)* | FTP | Senha das contas semeadas; gerada e salva em `CRED_FILE` na primeira instalação quando omitida |
| `FTP_UID_GID` | `2001` | FTP | UID/GID usado para `ftpuser` / `ftpgroup` |
| `FTP_BASE_DIR` | `/var/pure-ftpd` | FTP | Diretório base das contas FTP |
| `SSL_PATH` | `/etc/ssl/private` | FTP | Diretório do certificado TLS |
| `CRED_FILE` | `/root/ftp_credenciais.txt` | FTP | Arquivo com a senha FTP gerada, o hash SHA-512 e `DB_PASS` (chmod 600) |
| `ALLOW_DEFAULT_PASSWORDS` | `0` | Monitoramento / FTP | Use `1` **apenas em laboratório** para aceitar senhas padrão legadas |
| `DISABLE_APPARMOR` | `0` | DNS Recursivo | Use `1` para desativar AppArmor via GRUB (desativado por padrão) |
| `CLIENT_NET` | *(auto)* | DNS Recursivo | Rede de clientes em CIDR; defina como variável de ambiente, não como flag de CLI |
| `UNBOUND_MSG_CACHE` | `auto (RAM)` | DNS Recursivo | Sobrescreve `msg-cache-size` do Unbound |
| `UNBOUND_RRSET_CACHE` | `auto (RAM)` | DNS Recursivo | Sobrescreve `rrset-cache-size` do Unbound |
| `ASN` | *(prompt interativo)* | DNS Reverso; DNS Recursivo | Prompt/prefixo dos arquivos no reverso; no recursivo usa `--asn` ou prompt próprio |
| `DOMINIO` | *(prompt interativo)* | DNS Reverso | Domínio usado nos PTRs e no SOA |
| `BLOCO` | `4` | DNS Reverso | Opção padrão do radiolist de blocos IPv4 (1/2/4/8/16/32) |
| `IPV6` | *(auto/prompt)* | DNS Reverso | Endereço IPv6 usado para derivar a única zona `/32` |
| `PRIMARY_IF` | *(auto)* | DNS Reverso | Interface usada para detectar o IPv4/IPv6 local |
| `REV_DIR` | `/var/cache/bind/rev` | DNS Reverso | Diretório dos arquivos de zona gerados |
| `NAMED_CONF_LOCAL` | `/etc/bind/named.conf.local` | DNS Reverso | Arquivo de zonas locais, preservado entre marcadores |
| `CONNTRACK_MAX` | `auto (recursivo) / 10000000 (reverso)` | DNS Recursivo / Reverso | Valor de `nf_conntrack_max` |
| `CONNTRACK_BUCKETS` | `auto (recursivo) / 1592000 (reverso)` | DNS Recursivo / Reverso | Parâmetro `buckets` do módulo `nf_conntrack` |

> ⚠️ `DB_PASS` é obrigatório nos serviços que usam MariaDB. Os valores legados (`ZABBIX-SETUP`, `FTP-SETUP`) são rejeitados, salvo com `ALLOW_DEFAULT_PASSWORDS=1`.
>
> `DB_ROOT_PASS` é compartilhado por Monitoramento e FTP. No Debian, `root` normalmente autentica via socket local — deixe vazio; defina apenas se uma senha tiver sido configurada para o root do banco. Os scripts não alteram mais a senha do root.
>
> As senhas FTP são armazenadas no MariaDB como hash SHA-512 crypt (`MYSQLCrypt crypt`), nunca em texto claro. Reexecutar `monitoring.sh` preserva o banco e o histórico do Zabbix; reexecutar `ftp.sh` nunca sobrescreve as senhas das contas semeadas.
>
> O serviço `dns-recursivo.sh` aceita as flags `--reboot`, `--skip-bgp`, `--asn XXXXX`, `--help`/`-h`. A rede de clientes é definida pela variável de ambiente `CLIENT_NET=CIDR` (padrão: auto a partir da interface principal), não como flag de CLI. O reboot automático é **opcional** e é cancelado se alguma etapa falhar.
>
> O serviço `dns-reverso.sh` está disponível em `SERVICOS > DNS REVERSO` e também de forma standalone. Ele pergunta **ASN**, **domínio**, **bloco IPv4** (1/2/4/8/16/32 zonas) e **um endereço IPv6** (usado para derivar uma zona `/32`). Os blocos são alinhados para baixo no CIDR correto: a partir de `.243` com 4 zonas, gera `181.191.240.0/22` (`.240` a `.243`). Os arquivos de zona usam o prefixo `AS<asn>-`, o `named.conf.local` é preservado entre os marcadores `# >>> DNS REVERSO START/END` e o `named-checkzone` roda antes de reiniciar o BIND.

#### Mapeamento dos blocos de DNS reverso

| IPv4 local | Zonas | CIDR | Zonas `/24` geradas |
|---|---:|---|---|
| `181.191.243.198` | 1 | `/24` | `.243` |
| `181.191.243.198` | 2 | `/23` | `.242`–`.243` |
| `181.191.243.198` | 4 | `/22` | `.240`–`.243` |
| `181.191.243.198` | 8 | `/21` | `.240`–`.247` |
| `181.191.243.198` | 16 | `/20` | `.240`–`.255` |
| `181.191.243.198` | 32 | `/19` | `.224`–`.255` |

Cancelar qualquer prompt aborta antes de aplicar sysctl/NTP ou alterar zonas.

---

### Serviços com banco de dados

```bash
# root do MariaDB usa autenticação por socket; apenas DB_PASS é obrigatório
DB_PASS='senha-forte' bash scripts/services/monitoring.sh
DB_PASS='outra-senha-forte' bash scripts/services/ftp.sh

# FTP_PASS é gerada automaticamente; recupere em:
cat /root/ftp_credenciais.txt
```

<details>
<summary><b>🧾 Atalhos rápidos</b></summary>

| Tarefa | Comando |
|---|---|
| Executar o setup completo | `./setup_server.sh` |
| Instalar apenas um serviço | `DB_PASS='senha-forte' bash scripts/services/monitoring.sh` |
| Instalar zonas de DNS reverso | `bash scripts/services/dns-reverso.sh` (ou `SERVICOS > DNS REVERSO`) |
| Pré-preencher os prompts do reverso | `ASN=267456 DOMINIO=example.com.br BLOCO=4 IPV6=2001:db8::1 bash scripts/services/dns-reverso.sh` |
| Acompanhar o último provisionamento | `tail -f /var/log/setup.log` |
| Validar a configuração SSH manualmente | `sshd -t` |
| Verificar se a porta SSH personalizada está ouvindo | `ss -tlnp \| grep ${SSH_PORT:-29019}` |

</details>

## 📝 Logs

| Log | Caminho |
|---|---|
| Log principal do provisionamento | `/var/log/setup.log` |
| Log temporário do APT | `/tmp/setup-apt.log` |
| Log do provisionamento DNS | `/var/log/setup_trixie_<timestamp>.log` |
| Arquivos de zona reversa | `/var/cache/bind/rev/AS<asn>-*` |
| Credenciais FTP geradas | `/root/ftp_credenciais.txt` (chmod 600) |
| Credenciais do monitoramento | `/root/monitoring_credenciais.txt` (chmod 600) |

---

## ✅ Requisitos

- Debian 13 (Trixie)
- Privilégios de root
- Conexão com a internet
- `apt` · `bash` · `systemd` · `dialog` (além de `openssl`, instalado automaticamente pelo módulo FTP)

Alguns módulos de serviço têm dependências extras — confira o script em `scripts/services/`.

---

## 🧩 Adicionar um Serviço

1. Crie `scripts/services/<serviço>.sh` como script **standalone** (`#!/bin/bash`, `set -euo pipefail`). Importe `lib/common.sh` se quiser os helpers de log compartilhados.
2. Teste localmente: `bash scripts/services/<serviço>.sh`
3. Registre no `setup_server.sh`:
   - adicione a entrada na lista do `dialog --checklist`
   - mapeie no `case` de serviços dentro de `instalar_servicos()`: `case "NOME") instalar_servico "$SCRIPT_DIR/scripts/services/<serviço>.sh" "NOME" ;;` (`executar_selecionados()` cuida das categorias do menu)
4. Adicione o serviço ao [Catálogo de Serviços](#-catálogo-de-serviços) com sua finalidade e portas expostas.

---

## ⚠️ Considerações Operacionais

O Setup Server faz alterações **em nível de sistema**. Antes de executar em produção, revise:

- Acesso SSH e regras de firewall
- Repositórios APT
- Chaves SSH do root
- Configuração de rede e portas de serviços
- Serviços/configurações existentes que possam conflitar

> 🧪 **Teste em staging primeiro.** Sempre.

---

## 🧭 Princípios de Design

| Princípio | O que significa aqui |
|---|---|
| 🔁 **Reprodutibilidade** | Mesmo procedimento → mesma base, toda vez |
| 🧩 **Modularidade** | Serviços independentes do núcleo |
| 👁️ **Transparência** | Toda mudança é identificável e registrada |
| 🛠️ **Manutenibilidade** | Simples o suficiente para qualquer engenheiro de infra estender |
| ⚙️ **Eficiência Operacional** | Automatize o repetitivo — nunca esconda uma decisão |

---

## 🗺️ Roadmap

- [ ] Perfis de instalação
- [ ] Modo de provisionamento não interativo
- [ ] Gerenciamento de dependências entre serviços
- [x] Validação pós-instalação
- [x] Tratamento de erros aprimorado
- [ ] Relatórios de provisionamento
- [ ] Rollback de configuração
- [ ] Configuração centralizada de serviços
- [ ] Catálogo de serviços expandido
- [x] Suporte Debian 13 (Trixie)
- [ ] Testes de compatibilidade com Debian 14
- [ ] Modo de fallback para Debian 12 (Bookworm)
- [ ] Arquitetura de plugins modulares

---

## 🤝 Contribuição

Contribuições são bem-vindas! Novos módulos de serviço devem seguir o padrão modular existente:

1. Defina claramente os requisitos do serviço
2. Mantenha a lógica específica isolada
3. Valide a configuração antes de reiniciar qualquer serviço
4. Forneça logs estruturados e significativos
5. Evite valores hardcoded específicos do ambiente
6. Documente requisitos e portas expostas

O lint roda no CI via GitHub Actions (`shellcheck` + `bash -n`). Para validar localmente:

```bash
shellcheck install.sh setup_server.sh lib/*.sh scripts/*.sh scripts/services/*.sh
```

---

## 🔒 Segurança

Executa com **privilégios de root** e pode tocar em componentes críticos do SO. Sempre revise o código antes de executar scripts vindos de local externo:

- Configuração SSH
- Definições de repositórios
- Configuração de serviços e portas de rede
- Qualquer comando privilegiado

> 🚫 **Nunca execute um script não revisado diretamente contra infraestrutura crítica de produção.**

---

## 📄 Licença

Distribuído sob **Licença MIT**. Consulte o texto completo em [`LICENSE`](LICENSE).

---

<div align="center">

**Setup Server**
*Provisionamento de infraestrutura para ambientes ISP.*

`Linux` · `Networking` · `Automation` · `Infrastructure` · `ISP`

</div>
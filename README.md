<div align="center">

# ⚙️ Setup Server

**Server provisioning and infrastructure automation for ISP environments.**

![Debian](https://img.shields.io/badge/Debian-13%20Trixie-A81D33?style=for-the-badge&logo=debian&logoColor=white)
![Bash](https://img.shields.io/badge/Bash-5.x-4EAA25?style=for-the-badge&logo=gnu-bash&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-Linux-333333?style=for-the-badge&logo=linux&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-2F80ED?style=for-the-badge)

[![Typing SVG](https://readme-typing-svg.demolab.com?font=Fira+Code&size=20&pause=1000&color=4EAA25&center=true&vCenter=true&width=650&lines=Provision+Debian+ISP+servers+in+minutes;DNS+%C2%B7+Monitoring+%C2%B7+FTP+%C2%B7+SSH+hardening;One+command.+Zero+repetition.)](https://git.io/typing-svg)

![GitHub last commit](https://img.shields.io/github/last-commit/Glledson/Setup_Server?style=flat-square&color=orange)
![GitHub issues](https://img.shields.io/github/issues/Glledson/Setup_Server?style=flat-square&color=red)
![Maintained](https://img.shields.io/badge/Maintained%3F-yes-brightgreen?style=flat-square)

*Turn a fresh Debian 13 install into a hardened, monitored, production-ready ISP server — with one command.*

[**Install**](#-installation) · [**Services**](#-service-catalog) · [**Architecture**](#-architecture) · [**Contributing**](#-contributing)

🌐 [**English**](README.md) · [**Português (PT-BR)**](README.pt-BR.md)

</div>

---

## 🚀 TL;DR

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Glledson/Setup_Server/main/install.sh)"
```

Run it as `root` on a clean Debian 13 box, pick what you need from the interactive menu, and walk away with a hardened, monitored server. Full details below. ⬇️

---

## 📋 Table of Contents

| | | |
|---|---|---|
| [🔎 Overview](#-overview) | [🏗️ Architecture](#-architecture) | [🔄 Provisioning Workflow](#-provisioning-workflow) |
| [✨ Features](#-features) | [🧩 Service Catalog](#-service-catalog) | [🖥️ Interactive Interface](#-interactive-interface) |
| [📦 Installation](#-installation) | [⚙️ Configuration](#%EF%B8%8F-configuration) | [🧩 Adding a Service](#-adding-a-service) |
| [📝 Logging](#-logging) | [✅ Requirements](#-requirements) | [⚠️ Operational Considerations](#-operational-considerations) |
| [🧭 Design Principles](#-design-principles) | [🗺️ Roadmap](#-roadmap) | [🤝 Contributing](#-contributing) |
| [🔒 Security](#-security) | [📄 License](#-license) | |

---

## 🔎 Overview

Deploying a production server involves more than installing an OS. This toolkit automates the repetitive parts of that process:

✅ System updates & Trixie repository configuration
✅ Essential package installation
✅ SSH hardening, banners & key management
✅ Administrative environment customization (vim, bash, aliases)
✅ Monitoring with Zabbix + Grafana
✅ DNS recursive infrastructure with Unbound + FRR (BGP)
✅ DNS reverse zones with BIND9 (aligned IPv4 blocks + IPv6 /32)
✅ NTPsec server with CIDR ACL and NTP.br upstreams
✅ FTP server with Pure-FTPd + MariaDB
✅ RPKI: Routinator (validation/ROV) and Krill (certification authority)

Doing this by hand across dozens of servers doesn't scale — **Setup Server turns it into a repeatable, one-command workflow.**

> The goal isn't to replace administrative judgment — it's to automate the repetitive, well-defined parts so engineers can focus on the decisions that actually matter.

---

## 🏗️ Architecture

<details>
<summary><b>Click to expand the directory tree</b></summary>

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
│       ├── monitoring.sh
│       ├── ntpsec.sh
│       ├── rpki-ca.sh
│       └── rpki-validador.sh
│
├── .shellcheckrc
├── LICENSE
├── README.md
├── README.pt-BR.md
├── install.sh
└── setup_server.sh
```

</details>

| Path | Purpose |
|------|---------|
| 📁 `config/` | Configuration templates & system-level files |
| 📁 `lib/` | Reusable Bash functions shared across modules |
| 📁 `scripts/` | Numbered core system-preparation stages |
| 📁 `scripts/services/` | One isolated standalone script per service |
| 🎛️ `setup_server.sh` | Interactive `dialog`-based orchestrator |
| 🥾 `install.sh` | One-line bootstrap script |

The orchestrator sources `lib/` and the numbered `scripts/` stages, keeping only the menu and service dispatch logic. Each service is a standalone script under `scripts/services/` invoked as a subprocess.

---

## 🔄 Provisioning Workflow

```text
                     Debian Installation
                             │
                             ▼
                  ┌─────────────────────┐
                  │    Setup Server     │
                  └──────────┬──────────┘
                             │
           ┌─────────────────┼─────────────────┐
           │                 │                 │
           ▼                 ▼                 ▼
      System            Access            Environment
    Preparation         Security          Configuration
    (01-base)           (02-ssh)
           │                 │
           └────────┬────────┘
                    ▼
          Service Provisioning
                    │
        ┌───────────┬───────────┬───────────┐
        ▼           ▼           ▼           ▼
   Monitoring   DNS Recursive  DNS Reverse    FTP
   Zabbix+Graf  Unbound+FRR    BIND9 zones  Pure-FTPd
        │
        └──────────────┬──────────────┐
                       ▼              ▼
                 RPKI Validator     RPKI CA
                 Routinator + FRR   Krill (CA)
                       │
                       ▼
              Operational Server
```

The administrator always stays in control of which components go on which server.

---

## ✨ Features

### 🖥️ System Preparation
APT setup for Debian 13 (Trixie) · full upgrade · admin utilities · Vim config · root shell customization — a consistent baseline on every box.

### 🔐 SSH Configuration
| Setting | Value |
|---|---|
| Protocol | SSH 2 only |
| Root login | `PermitRootLogin prohibit-password` |
| Custom port | Asked interactively (default `SSH_PORT` = **`29019`**, range 1-65535) |
| Debian banner | Disabled |
| Pre-auth banner | Enabled |
| Validation | `sshd -t` before every restart |

> ⚠️ **Heads up:** confirm the new SSH port is allowed by your firewall *before* applying this remotely — nobody wants to get locked out of a box three states away.
>
> 💬 Selecting **SSH** in the menu opens a dialog asking for the port (1-65535), pre-filled with `SSH_PORT`. Cancelling the dialog keeps the current value.

### 🛠️ Administrative Environment
`fzf` · `grc` · `bash-completion` · colored output · custom `ls`/network aliases · standardized prompt.

### 🔑 SSH Key Management
Adds your public key to `/root/.ssh/authorized_keys` with correct permissions. The key can be provided interactively or via the `SSH_PUB_KEY` environment variable.

> 🔒 **Security note:** no keys are embedded in the repository. Always review and rotate access keys per your org's access-control policy.

### 🪧 Login Banners
- **Pre-auth:** `/etc/issue.net` shows an access notice before login.
- **Post-auth:** dynamic profile script uses the hostname as the box title and prints local IP, date/time, and an access notice on every login.

---

## 🧩 Service Catalog

| Service | Script | Technology / Purpose |
|---|---|---|
| 📊 Monitoring | `scripts/services/monitoring.sh` | Zabbix (server + Agent 2) + Grafana |
| 🌐 DNS Recursive | `scripts/services/dns-recursivo.sh` | Unbound + FRR (BGP) |
| 🔎 DNS Reverse | `scripts/services/dns-reverso.sh` | BIND9 reverse zones (aligned IPv4 CIDR blocks + IPv6 /32) |
| 🕒 NTPsec | `scripts/services/ntpsec.sh` | NTPsec time server (UDP/123) with CIDR-based ACL |
| 🗂️ FTP | `scripts/services/ftp.sh` | Pure-FTPd with MariaDB backend |
| 🛡️ RPKI Validator | `scripts/services/rpki-validador.sh` | Routinator (RTR `127.0.0.1:3323`, HTTP `127.0.0.1:8323`) + optional FRR ROV |
| 🪪 RPKI CA | `scripts/services/rpki-ca.sh` | Krill CA (`127.0.0.1:3000`) with RFC 8183 child/publisher requests |

Modular by design — drop a new standalone script into `scripts/services/` and register it in the service menu of `setup_server.sh`.

---

## 🖥️ Interactive Interface

```text
SETUP :: Setup do servidor

  PREPARAR   Sources, upgrade, packages and environment
  SSH        Port, key and banners
  SERVICOS   Zabbix, DNS, NTP, FTP and RPKI
  LIMPEZA    Clear temporary files
  SAIR       Exit
```

Each category opens a submenu with the granular options:

```text
PREPARAR > SOURCES / UPDATE / PACOTES / BASHCOMP / VIM / BASHRC
SSH      > SSH / SSHKEY / BANNERPRE / BANNERPOS
SERVICOS > MONITORAMENTO / DNS RECURSIVO / DNS REVERSO / NTPSEC / FTP / RPKI VALIDADOR / RPKI CA
```

`DNS REVERSO` opens the same ASN/domain/block/IPv6 prompts as the standalone script.

One tool, many server roles:

```text
🌐 DNS Server        🔎 Reverse DNS         📊 Monitoring Server   🕒 NTP Server
└── DNS Recursive    └── BIND9 zones       └── Zabbix + Grafana   └── NTPsec
    (Unbound + FRR)                                             (CIDR ACL)

🗂️ FTP Server        🛡️ RPKI Validator     🪪 RPKI CA
└── Pure-FTPd        └── Routinator + FRR  └── Krill
    + MariaDB
└── Routinator + FRR  └── Krill
```

---

## 📦 Installation

**⚡ One-liner** (clean Debian, run as `root`):

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/Glledson/Setup_Server/main/install.sh)"
```

> The bootstrap installs `dialog` and uses it for its status/error screens. Without an interactive TTY (for example, piped input), it falls back to plain text. It clones the repository into `/root/Setup_Server` and removes it on exit.

**🔧 Manual:**

```bash
git clone https://github.com/Glledson/Setup_Server.git
cd Setup_Server
chmod +x setup_server.sh
./setup_server.sh
```

---

## ⚙️ Configuration

Behavior can be adjusted through environment variables, without editing the scripts:

| Variable | Default | Used by | Purpose |
|---|---|---|---|
| `LOG_FILE` | `/var/log/setup.log` | All modules except `dns-recursivo.sh` | Main provisioning log; the recursive DNS module fixes `/var/log/setup_trixie_<timestamp>.log` |
| `APT_LOG` | `/tmp/setup-apt.log` | Preparation | Temporary APT output |
| `BACKUP_DIR` | `/root/setup_backup_<timestamp>` | All modules except `dns-recursivo.sh` | Backup destination; reverse DNS saves `named.conf.local.bak` here; recursive DNS fixes its own timestamped directory |
| `SSH_PUB_KEY` | *(interactive prompt)* | SSH key | Public key added to `/root/.ssh/authorized_keys` |
| `SSH_PORT` | `29019` | SSH config | Default value pre-filled in the port prompt |
| `DB_PASS` | *(required; FTP prompts)* | Monitoring / FTP | Password of the service DB user (`zabbix` / `pureftpd`); FTP asks via `dialog` when omitted (text prompt without a TTY) |
| `DB_ROOT_PASS` | *(empty = socket auth)* | Monitoring / FTP | MariaDB root password, only when root does not use socket authentication |
| `DB_NAME` | `pureftpd` | FTP | Name of the Pure-FTPd database |
| `DB_USER` | `pureftpd` | FTP | Pure-FTPd database user |
| `FTP_PASS` | *(generated)* | FTP | Password for seeded FTP accounts; generated when omitted. An explicit value is used for **new** accounts only — existing passwords are never overwritten |
| `FTP_UID_GID` | `2001` | FTP | UID/GID used for `ftpuser` / `ftpgroup` |
| `FTP_BASE_DIR` | `/var/pure-ftpd` | FTP | Base directory for FTP accounts |
| `SSL_PATH` | `/etc/ssl/private` | FTP | Directory of the TLS certificate |
| `CRED_FILE` | `/root/ftp_credenciais.txt` | FTP | Written (chmod 600) only when `FTP_PASS` was generated **and** at least one account was created; contains the FTP password, its SHA-512 hash and `DB_PASS` |
| `FTP_YES` | `0` | FTP | `1` skips the confirmation prompt (unattended runs; `DB_PASS` must still be supplied) |
| `ALLOW_DEFAULT_PASSWORDS` | `0` | Monitoring / FTP | Set to `1` **only in labs** to allow legacy default passwords |
| `NTPSEC_IPV4_PUBLIC` | *(interactive prompt)* | NTPsec | Public IPv4 block in CIDR notation, added to the allowed networks; `nenhum` skips the rule |
| `NTPSEC_IPV6_PUBLIC` | *(interactive prompt)* | NTPsec | Public IPv6 block in CIDR notation, added to the allowed networks; `nenhum` skips the rule |
| `NTPSEC_CONFIG_IPV6` | `ask` | NTPsec | `ask` prompts whether to configure IPv6; `1` configures it; `0` skips it (useful without a TTY) |
| `NTPSEC_SERVERS` | *(NTP.br servers)* | NTPsec | Upstream servers separated by spaces; overrides the default NTP.br list |
| `NTPSEC_CONF` | `/etc/ntpsec/ntp.conf` | NTPsec | Configuration file; manual lines outside the markers are preserved |
| `NTPSEC_YES` | `0` | NTPsec | `1` skips the confirmation prompt (blocks must still be provided) |
| `RPKI_RTR_LISTEN` | `0.0.0.0:3323,[::1]:3323` | RPKI Validator | RTR listen addresses (comma-separated) |
| `RPKI_HTTP_LISTEN` | `0.0.0.0:8323,[::1]:8323` | RPKI Validator | HTTP status/validity addresses |
| `RPKI_BIND_ALL` | `1` | RPKI Validator | `1` binds RTR/HTTP on `0.0.0.0` (IPv4); `0` restricts to localhost |
| `RPKI_LOG_LEVEL` | `INFO` | RPKI Validator | Routinator log level |
| `RPKI_REFRESH` | `600` | RPKI Validator | Repository refresh interval (seconds) |
| `RPKI_FRR_ROV` | `ask` | RPKI Validator | `1`/`0`/`ask` — inject the RPKI/ROV block into `frr.conf` |
| `RPKI_CONFIG` | `/etc/routinator/routinator.conf` | RPKI Validator | Routinator configuration file |
| `RPKI_CACHE_DIR` | `/var/lib/routinator/rpki-cache` | RPKI Validator | Routinator repository cache |
| `RPKI_WAIT_SECONDS` | `180` | RPKI Validator | How long to wait for the first valid VRPs |
| `RPKI_YES` | `0` | RPKI Validator | `1` skips the confirmation prompt (unattended runs) |
| `KRILL_LOG_LEVEL` | `warn` | RPKI CA | Krill log level (`off`/`error`/`warn`/`info`/`debug`/`trace`) |
| `KRILL_CACHE_DIR` | `/var/lib/krill/data` | RPKI CA | Krill data directory |
| `KRILL_TOKEN` | `/root/krill_token.txt` | RPKI CA | Admin token file (chmod 600, preserved on re-run) |
| `KRILL_CRED_FILE` | `/root/krill_credenciais.txt` | RPKI CA | Credentials summary (chmod 600) |
| `KRILL_CA_DIR` | `/root/rpki-ca` | RPKI CA | RFC 8183 XMLs and flow notes |
| `KRILL_CA_HANDLE` | *(interactive prompt)* | RPKI CA | CA handle used by `krillc` |
| `KRILL_PORT` | `3000` | RPKI CA | Krill HTTPS port |
| `KRILL_IP` | `0.0.0.0` | RPKI CA | Listen address (comma-separated for several); `127.0.0.1` restricts to localhost |
| `KRILL_SERVICE_URI` | `https://localhost:3000/` | RPKI CA | Public base URI (needed when acting as parent/publication server); when exposed by IP and left at the default it becomes `https://<ip>:3000/` |
| `KRILL_CONF` | `/etc/krill.conf` | RPKI CA | Krill configuration file |
| `KRILL_YES` | `0` | RPKI CA | `1` skips the confirmation prompt (unattended runs) |
| `DISABLE_APPARMOR` | `0` | DNS Recursive | Set to `1` to disable AppArmor through GRUB (off by default) |
| `CLIENT_NET` | *(auto)* | DNS Recursive | Client network in CIDR notation; set as an environment variable, not a CLI flag |
| `UNBOUND_MSG_CACHE` | `auto (RAM)` | DNS Recursive | Overrides Unbound `msg-cache-size` |
| `UNBOUND_RRSET_CACHE` | `auto (RAM)` | DNS Recursive | Overrides Unbound `rrset-cache-size` |
| `UNBOUND_CONF_DIR` | `/etc/unbound/unbound.conf.d` | DNS Recursive | Directory for the numbered Unbound fragments; it must be included by `unbound.conf` |
| `ASN` | *(interactive prompt)* | DNS Reverse; DNS Recursive | Reverse prompt/file prefix (required without a TTY); recursive uses `--asn`/`--skip-bgp` or its own prompt |
| `DOMINIO` | *(interactive prompt)* | DNS Reverse | Domain used in the PTR records and SOA (required without a TTY) |
| `BLOCO` | `4` | DNS Reverse | Default option in the IPv4 block radiolist (1/2/4/8/16/32); also accepted without a TTY |
| `IPV6` | *(auto/interactive)* | DNS Reverse | IPv6 address used to derive the single `/32` reverse zone (required without a TTY if not detected) |
| `PRIMARY_IF` | *(auto)* | DNS Reverse | Interface used to detect the local IPv4/IPv6 |
| `REV_DIR` | `/var/cache/bind/rev` | DNS Reverse | Directory for the generated zone files |
| `NAMED_CONF_LOCAL` | `/etc/bind/named.conf.local` | DNS Reverse | Local zones file, preserved between markers |
| `CONNTRACK_MAX` | `auto (recursive) / 10000000 (reverse)` | DNS Recursive / Reverse | `nf_conntrack_max` value |
| `CONNTRACK_BUCKETS` | `auto (recursive) / 1592000 (reverse)` | DNS Recursive / Reverse | `nf_conntrack` module `hashsize` parameter (initial bucket count) |

> ⚠️ `DB_PASS` is mandatory for MariaDB-backed services. Legacy defaults (`ZABBIX-SETUP`, `FTP-SETUP`) are rejected unless `ALLOW_DEFAULT_PASSWORDS=1`.
>
> `DB_ROOT_PASS` is shared by Monitoring and FTP. On Debian, `root` normally authenticates through the local Unix socket, so leave it empty; set it only if a password was configured for the DB root user. The scripts no longer change the root password.
>
> FTP passwords are stored in MariaDB as SHA-512 crypt hashes (`MYSQLCrypt crypt`), never in cleartext. Re-running `monitoring.sh` preserves the Zabbix database and history; re-running `ftp.sh` never overwrites seeded account passwords.
>
> `DB_PASS` for FTP and monitoring is interpolated into SQL and config files (`mysql.conf`, `zabbix.conf.php`, `zabbix_server.conf`), so only `A-Z a-z 0-9 @ . _ + -` are accepted. Without a TTY, provide `DB_PASS` in the environment and set `FTP_YES=1` to skip the confirmation.
>
> The `dns-recursivo.sh` service accepts the flags `--reboot`, `--skip-bgp`, `--asn XXXXX`, `--help`/`-h`. The client network is set through the environment variable `CLIENT_NET=CIDR` (default: auto-detected from the primary interface), not as a CLI flag. Automatic reboot is **opt-in** and is cancelled if any step fails. Unbound configuration is written as numbered fragments in `UNBOUND_CONF_DIR` — `10-network.conf`, `20-acl.conf`, `30-performance.conf`, `40-logging.conf`, `50-paths.conf`, `60-dnssec.conf`, `70-resolver.conf`, `80-blocklist.conf` and `90-auth-zone-root.conf` — and validated with `unbound-checkconf` before the service is restarted. The old monolithic `setup.conf` is removed automatically (backed up in `$BACKUP_DIR`).
>
> The `dns-reverso.sh` service is available both in `SERVICOS > DNS REVERSO` and standalone. It prompts for **ASN**, **domain**, **IPv4 block** (1/2/4/8/16/32 zones) and **one IPv6 address** (used to derive a `/32` zone). Blocks are aligned downward to the correct CIDR: from `.243` with 4 zones it creates `181.191.240.0/22` (`.240`–`.243`). Zone files are prefixed with `AS<asn>-`, `named.conf.local` is preserved between `# >>> DNS REVERSO START/END` markers, and `named-checkzone` runs before BIND is restarted.
>
> **NTPsec.** The module asks for the public IPv4 and IPv6 blocks (with suggestions detected from the default route) and also allows `100.64.0.0/10`, `192.168.0.0/16`, `172.16.0.0/12` and `10.0.0.0/8`. Rules use `restrict <CIDR> kod limited nomodify` — queries/synchronization allowed, no modification. The default is `restrict default ignore` (drops unlisted sources) combined with `restrict source ...`, which allows upstream replies; **`noserve` is not used** because it also discards replies from the configured time servers. The module also writes an explicit `restrict <IP>` for each NTP.br server. By default it synchronizes with **NTP.br** servers (IPv4 and IPv6: `a.st1`, `c.st1`, `d.st1`, `e.st1`, `a/b/c.ntp.br` plus the `nu`/`jd`/`ce` GPS hosts); use `NTPSEC_SERVERS` to replace the list. Configuration lives between `# >>> NTPSEC START` / `# <<< NTPSEC END`, with a backup in `$BACKUP_DIR`. Open **UDP/123** in the firewall for the authorized networks. Before the IPv6 block, the module asks whether to configure it: the default is **Yes** when a global IPv6 address is detected and **No** otherwise. Answering No writes no IPv6 rule. If you choose to configure it but have no block, type `nenhum` — the module will not write an empty `restrict` rule and will repeat the question if the field is left blank. Without a TTY, set `NTPSEC_IPV4_PUBLIC`, `NTPSEC_CONFIG_IPV6=0` (or `1` with `NTPSEC_IPV6_PUBLIC`) and `NTPSEC_YES=1`.
>
> **RPKI modules.** `RPKI VALIDADOR` installs Routinator from the NLnet Labs Debian repository and serves RTR on `0.0.0.0:3323`/`[::1]:3323`, with HTTP status and validity checks on `0.0.0.0:8323`/`[::1]:8323` — reachable through the interface IP. With `RPKI_FRR_ROV=ask` (default) it can add the `rpki` cache and the `RPKI-ROV-IN` route-map to `frr.conf` between `# >>> RPKI ROV START` / `# <<< RPKI ROV END`; applying that route-map to BGP neighbors stays **manual**. Run the recursive DNS module first so FRR and `frr-rpki-rtrlib` exist (the `dns-recursivo.sh` re-run also preserves the RPKI block). `RPKI CA` installs Krill from the same repository, listens on `0.0.0.0:3000` by default (`https://<interface-ip>:3000/`), creates a CA handle and writes `child-request.xml` and `publisher-request.xml` to `/root/rpki-ca/`. Sending the Child Request to NIC.br and importing the returned parent/repository responses with `krillc parents add` and `krillc repo configure` is an operational step and is **not** automated.
>
> **Access and restriction.** Both modules install reachable through the server IP; the dialog asks whether you want to **restrict** to localhost (default: No). To restrict later use `RPKI_BIND_ALL=0` (Routinator) or `KRILL_IP=127.0.0.1` (Krill). Open only the needed ports in the firewall:
>
> ```bash
> # restrict to localhost (optional)
> RPKI_BIND_ALL=0 bash scripts/services/rpki-validador.sh
> KRILL_IP=127.0.0.1 bash scripts/services/rpki-ca.sh
>
> # then, using the server interface IP:
> #   http://<interface-ip>:8323/
> #   https://<interface-ip>:3000/
> # example firewall rule (adjust the source)
> nft add rule inet filter input ip saddr <source> tcp dport { 8323, 3000 } accept
> ```
>
> Krill serves HTTPS with a self-signed certificate (browser warning) and its UI/API require the admin token. RTR (`3323`) and Routinator HTTP have no authentication — restrict them by firewall/source IP, or keep RTR on localhost (`RPKI_RTR_LISTEN=127.0.0.1:3323,[::1]:3323`). If Krill will act as a parent/publication server for remote CAs, set `KRILL_SERVICE_URI` to the public FQDN (`https://...`).
>
> Full walkthrough (install, verification, firewall and troubleshooting): [`docs/RPKI-ACESSO.md`](docs/RPKI-ACESSO.md) (Portuguese).

#### DNS Reverse block mapping

| Local IPv4 | Zones | CIDR | Generated `/24` zones |
|---|---:|---|---|
| `181.191.243.198` | 1 | `/24` | `.243` |
| `181.191.243.198` | 2 | `/23` | `.242`–`.243` |
| `181.191.243.198` | 4 | `/22` | `.240`–`.243` |
| `181.191.243.198` | 8 | `/21` | `.240`–`.247` |
| `181.191.243.198` | 16 | `/20` | `.240`–`.255` |
| `181.191.243.198` | 32 | `/19` | `.224`–`.255` |

Cancelling any prompt aborts before sysctl/NTP/zone changes are applied.

---

### Database-backed services

```bash
# MariaDB root uses socket auth; only DB_PASS is mandatory
DB_PASS='senha-forte' bash scripts/services/monitoring.sh

# For FTP, FTP_YES=1 is required when there is no interactive terminal;
# FTP_PASS is generated automatically on first install.
FTP_YES=1 DB_PASS='outra-senha-forte' bash scripts/services/ftp.sh
cat /root/ftp_credenciais.txt   # only if a password was generated and accounts were created
```

<details>
<summary><b>🧾 Quick command cheatsheet</b></summary>

| Task | Command |
|---|---|
| Run full interactive setup | `./setup_server.sh` |
| Install only one service | `DB_PASS='senha-forte' bash scripts/services/monitoring.sh` |
| Install NTPsec with NTP.br | `NTPSEC_IPV4_PUBLIC=200.0.0.0/24 NTPSEC_IPV6_PUBLIC=2804:db8::/32 NTPSEC_YES=1 bash scripts/services/ntpsec.sh` (or `SERVICOS > NTPSEC`) |
| Install reverse DNS zones | `bash scripts/services/dns-reverso.sh` (or `SERVICOS > DNS REVERSO`) |
| Pre-fill reverse DNS prompts | `ASN=267456 DOMINIO=example.com.br BLOCO=4 IPV6=2001:db8::1 bash scripts/services/dns-reverso.sh` |
| Install reverse DNS without a TTY | `ASN=267456 DOMINIO=example.com.br IPV6=2001:db8::1 bash scripts/services/dns-reverso.sh` |
| Install the RPKI validator | `bash scripts/services/rpki-validador.sh` (or `SERVICOS > RPKI VALIDADOR`) |
| Install the RPKI CA | `KRILL_CA_HANDLE=isp-ca bash scripts/services/rpki-ca.sh` (or `SERVICOS > RPKI CA`) |
| Check Routinator status | `curl -s http://127.0.0.1:8323/status` |
| Check a route origin | `curl -s 'http://127.0.0.1:8323/validity?asn=267456&prefix=181.191.243.0/24'` |
| List Krill CAs | `krillc list` |
| Check the last provisioning run | `tail -f /var/log/setup.log` |
| Validate SSH config manually | `sshd -t` |
| Check the custom SSH port is listening | `ss -tlnp \| grep ${SSH_PORT:-29019}` |

</details>

## 📝 Logging

| Log | Path |
|---|---|
| Main provisioning log | `/var/log/setup.log` |
| Temporary APT log | `/tmp/setup-apt.log` |
| DNS provisioning log | `/var/log/setup_trixie_<timestamp>.log` |
| Reverse zone files | `/var/cache/bind/rev/AS<asn>-*` |
| NTPsec configuration | `/etc/ntpsec/ntp.conf` |
| Generated FTP credentials | `/root/ftp_credenciais.txt` (chmod 600) |
| Monitoring credentials | `/root/monitoring_credenciais.txt` (chmod 600) |
| Routinator config / cache | `/etc/routinator/routinator.conf`, `/var/lib/routinator/rpki-cache` |
| Krill credentials | `/root/krill_credenciais.txt` (chmod 600) |
| RPKI RFC 8183 requests | `/root/rpki-ca/child-request.xml`, `/root/rpki-ca/publisher-request.xml` |

---

## ✅ Requirements

- Debian 13 (Trixie)
- Root privileges
- Internet connectivity
- `apt` · `bash` · `systemd` · `dialog` (plus `openssl`, installed automatically by the FTP and RPKI CA modules)

Some service modules have extra dependencies — check the script under `scripts/services/`. Routinator and Krill are installed from the NLnet Labs Debian repository (Trixie packages are published for `amd64`).

---

## 🧩 Adding a Service

1. Create `scripts/services/<service>.sh` as a **standalone** script (`#!/bin/bash`, `set -euo pipefail`). Source `lib/common.sh` when you want shared logging helpers.
2. Test it locally: `bash scripts/services/<service>.sh`
3. Register it in `setup_server.sh`:
   - add the entry to the `dialog --checklist` list
   - map it in the service `case` inside `instalar_servicos()`: `case "NAME") instalar_servico "$SCRIPT_DIR/scripts/services/<service>.sh" "NAME" ;;` (`executar_selecionados()` handles the menu categories)
4. Add the service to the [Service Catalog](#-service-catalog) with its purpose and any exposed ports.

---

## ⚠️ Operational Considerations

Setup Server makes **system-level changes**. Before running against production, review:

- SSH access & firewall rules
- APT repositories
- Root SSH keys
- Network configuration & service ports
- Existing services/configs that could conflict

> 🧪 **Test in staging first.** Always.

---

## 🧭 Design Principles

| Principle | What it means here |
|---|---|
| 🔁 **Reproducibility** | Same procedure → same baseline, every time |
| 🧩 **Modularity** | Services stay independent from the core |
| 👁️ **Transparency** | Every change is identifiable and logged |
| 🛠️ **Maintainability** | Simple enough for any infra engineer to extend |
| ⚙️ **Operational Efficiency** | Automate the repetitive — never hide a decision |

---

## 🗺️ Roadmap

- [ ] Installation profiles
- [ ] Non-interactive provisioning mode
- [ ] Service dependency management
- [x] Post-installation validation
- [x] Improved error handling
- [ ] Provisioning reports
- [ ] Configuration rollback
- [ ] Centralized service configuration
- [ ] Expanded ISP service catalog
- [x] Debian 13 (Trixie) support
- [ ] Debian 14 forward-compatibility testing
- [ ] Legacy Debian 12 (Bookworm) fallback mode
- [ ] Modular plugin architecture

---

## 🤝 Contributing

Contributions welcome! New service modules should follow the existing modular pattern:

1. Clearly define the service's requirements
2. Keep service-specific logic isolated
3. Validate config before restarting any service
4. Provide meaningful, structured logging
5. Avoid hard-coded environment-specific values
6. Document requirements and exposed ports

Lint runs in CI via GitHub Actions (`shellcheck` + `bash -n`). To check locally:

```bash
shellcheck install.sh setup_server.sh lib/*.sh scripts/*.sh scripts/services/*.sh
```

---

## 🔒 Security

Runs with **root privileges** and can touch critical OS components. Always review the source before running scripts from an external location:

- SSH configuration
- Repository definitions
- Service configuration & network ports
- Any privileged command

> 🚫 **Never run an unreviewed script directly against critical production infrastructure.**

---

## 📄 License

Distributed under the **MIT License**. See [`LICENSE`](LICENSE) for the full text.

---

<div align="center">

**Setup Server**
*Infrastructure provisioning for ISP environments.*

`Linux` · `Networking` · `Automation` · `Infrastructure` · `ISP`

</div>
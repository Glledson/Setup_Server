#!/bin/bash
# =============================================================================
# Script de Provisionamento: DNS Recursivo (Unbound) + BGP (FRR)
# Compatível com: Debian 13 "Trixie" (kernel 6.12 LTS, systemd 257, FRR 10.3)
# Versão: 3.2
# =============================================================================
# USO: bash scripts/services/dns-recursivo.sh [--reboot] [--skip-bgp] [--asn XXXXX]
# =============================================================================

set -uo pipefail

# =============================================================================
# CONSTANTES E CONFIGURAÇÕES GLOBAIS
# =============================================================================

RUN_TS=$(date +%Y%m%d_%H%M%S)
readonly RUN_TS
VERSION="3.2-$(date +%Y%m%d)"
readonly VERSION
SCRIPT_NAME=$(basename "$0")
readonly SCRIPT_NAME
readonly LOG_FILE="/var/log/setup_trixie_${RUN_TS}.log"
readonly BACKUP_DIR="/root/setup_backup_${RUN_TS}"

# IPs fixos dos loopbacks DNS
readonly DNS_LO_IPV4_1="10.10.10.10"
readonly DNS_LO_IPV4_2="10.10.11.11"
readonly DNS_LO_IPV6_1="fc00::10:10:10:10"
readonly DNS_LO_IPV6_2="fc00::10:10:11:11"

# Diretório dos fragmentos gerenciados do Unbound. O /etc/unbound/unbound.conf
# do Debian inclui /etc/unbound/unbound.conf.d/*.conf; se apontar para outro
# diretório, garanta que ele esteja incluído no arquivo principal.
UNBOUND_CONF_DIR="${UNBOUND_CONF_DIR:-/etc/unbound/unbound.conf.d}"
readonly UNBOUND_CONF_DIR

# Flags de controle
OPT_REBOOT=false
OPT_ASN=""
STEP_FAILURES=0

# =============================================================================
# CORES E FUNÇÕES DE OUTPUT
# =============================================================================

RED='\e[31m'; GREEN='\e[32m'; YELLOW='\e[33m'; CYAN='\e[36m'
BLUE='\e[34m'; BOLD='\e[1m'; RESET='\e[0m'

_log() {
    local level="$1"; shift
    local msg="$*"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    case "$level" in
        INFO)  printf "${CYAN}[INFO]${RESET}  %s\n" "$msg" ;;
        OK)    printf "${GREEN}[OK]${RESET}    %s\n" "$msg" ;;
        WARN)  printf "${YELLOW}[WARN]${RESET}  %s\n" "$msg" ;;
        ERROR) printf "${RED}[ERROR]${RESET} %s\n" "$msg" >&2 ;;
        STEP)  printf "  ${BLUE}→${RESET} %-55s" "$msg" ;;
        PASS)  printf '%sOK%s\n' "$GREEN" "$RESET" ;;
        FAIL)  printf '%sFALHOU%s\n' "$RED" "$RESET" ;;
        SKIP)  printf '%sJÁ FEITO%s\n' "$YELLOW" "$RESET" ;;
        HEAD)  printf '\n%s%s══ %s ══%s\n' "$BOLD" "$CYAN" "$msg" "$RESET" ;;
    esac
    echo "[$ts] [$level] $msg" >> "$LOG_FILE" 2>/dev/null || true
}

info()    { _log INFO  "$*"; }
ok()      { _log OK    "$*"; }
warn()    { _log WARN  "$*"; }
error()   { _log ERROR "$*"; }
section() { _log HEAD  "$*"; }

step() {
    local desc="$1"; shift
    _log STEP "$desc"
    local output
    local rc=0
    output=$("$@" 2>&1) || rc=$?
    echo "$output" >> "$LOG_FILE" 2>/dev/null || true
    if [ $rc -eq 0 ]; then
        _log PASS
    else
        _log FAIL
        STEP_FAILURES=$((STEP_FAILURES + 1))
        error "Comando falhou (rc=$rc): $*"
        error "Saída: $output"
    fi
    return $rc
}

step_soft() {
    local desc="$1"; shift
    _log STEP "$desc"
    local output
    local rc=0
    output=$("$@" 2>&1) || rc=$?
    echo "$output" >> "$LOG_FILE" 2>/dev/null || true
    if [ $rc -eq 0 ]; then _log PASS; else _log WARN; fi
    return $rc
}

die() {
    error "$*"
    error "Log salvo em: $LOG_FILE"
    exit 1
}

# O setup_server.sh executa os modulos com o stdin em EOF; o terminal do
# operador continua em /dev/tty. Sem TTY, o dialog nao pode ser usado.
tem_tty() {
    if [ -c /dev/tty ] && { true < /dev/tty; } 2> /dev/null; then
        return 0
    fi
    [ -t 0 ] && [ -t 1 ]
}

# =============================================================================
# PARSING DE ARGUMENTOS CLI
# =============================================================================

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --reboot)     OPT_REBOOT=true ;;
            --skip-bgp)   OPT_ASN="00000" ;;
            --asn)        shift; OPT_ASN="${1:-}" ;;
            --help|-h)
                echo "Uso: $SCRIPT_NAME [--reboot] [--skip-bgp] [--asn XXXXX]"
                echo "  --reboot      Reinicia ao final (padrão: não reiniciar)"
                echo "  --skip-bgp    Pula configuração BGP (equivalente a --asn 00000)"
                echo "  --asn XXXXX   Define ASN sem prompt interativo (00000 = sem BGP)"
                echo "  (env) CLIENT_NET=CIDR redefine a rede de clientes (padrão: auto a partir da interface principal)"
                exit 0
                ;;
            *) warn "Argumento desconhecido: $1" ;;
        esac
        shift
    done
}

# =============================================================================
# VALIDAÇÕES INICIAIS
# =============================================================================

check_root() {
    [[ $EUID -eq 0 ]] || die "Este script deve ser executado como root."
}

check_debian_trixie() {
    if [[ -f /etc/os-release ]]; then
        local codename pretty
        codename=$(grep -Po '(?<=^VERSION_CODENAME=).+' /etc/os-release | tr -d '"' || true)
        pretty=$(grep -Po '(?<=^PRETTY_NAME=).+' /etc/os-release | tr -d '"' || true)
        if [[ "${codename:-}" != "trixie" ]]; then
            warn "Sistema detectado: ${pretty:-desconhecido}"
            warn "Este script foi otimizado para Debian 13 Trixie."
        fi
    fi
}

init_backup() {
    mkdir -p "$BACKUP_DIR"
    info "Backups de arquivos originais em: $BACKUP_DIR"
}

backup_file() {
    local file="$1"
    if [[ -f "$file" ]]; then
        cp -p "$file" "$BACKUP_DIR/$(basename "$file").bak" 2>/dev/null || true
    fi
}

# Extrai o bloco gerenciado pelo rpki-validador.sh, se presente.
# Assim a regeneracao do frr.conf nao apaga a configuracao de ROV.
extrair_bloco_rpki() {
    local arquivo="$1"
    [[ -f "$arquivo" ]] || return 0
    awk '/^# >>> RPKI ROV START/ { dentro = 1 }
         dentro { print }
         /^# <<< RPKI ROV END/ { dentro = 0 }' "$arquivo"
}

# =============================================================================
# SEÇÃO 1 — COLETA DE INFORMAÇÕES DE REDE E ASN
# =============================================================================

collect_network_info() {
    section "DETECÇÃO DE REDE"

    local route_output
    route_output=$(ip route show 2>/dev/null) || true

    PRIMARY_IF=""
    PRIMARY_IF=$(echo "$route_output" | awk '/^default/ {print $5; exit}')
    if [[ -z "$PRIMARY_IF" ]]; then
        PRIMARY_IF=$(ip -4 addr show 2>/dev/null \
            | awk '/^[0-9]+:/ && !/loopback/ {gsub(":",""); print $2; exit}')
    fi
    if [[ -z "$PRIMARY_IF" ]]; then
        die "Não foi possível detectar a interface de rede primária."
    fi

    ipv4_address=$(ip -4 addr show "$PRIMARY_IF" | awk '/inet / {split($2,a,"/"); print a[1]; exit}')
    ipv4_gateway=$(ip route show default dev "$PRIMARY_IF" | awk '/default/ {print $3; exit}')
    ipv6_address=$(ip -6 addr show "$PRIMARY_IF" scope global | awk '/inet6/ {split($2,a,"/"); print a[1]; exit}')
    ipv6_gateway=$(ip -6 route show default dev "$PRIMARY_IF" | awk '/default/ {print $3; exit}')

    [[ -n "$ipv4_address" ]] || die "Não foi possível detectar o endereço IPv4 em $PRIMARY_IF."
    [[ -n "$ipv4_gateway" ]] || die "Não foi possível detectar o gateway IPv4."

    IPV6_PREFIX=""
    HAS_IPV6=false
    if [[ -n "$ipv6_address" && -n "$ipv6_gateway" ]]; then
        HAS_IPV6=true
        if command -v python3 &>/dev/null; then
            IPV6_PREFIX=$(python3 -c "
import ipaddress, sys
try:
    net = ipaddress.IPv6Network('${ipv6_address}/32', strict=False)
    print(str(net))
except Exception:
    sys.exit(1)
" 2>/dev/null) || IPV6_PREFIX=""
        fi
        if [[ -z "$IPV6_PREFIX" ]]; then
            IPV6_PREFIX=$(echo "$ipv6_address" | awk -F: '{printf "%s:%s::/32\n",$1,$2}')
        fi
    else
        warn "IPv6 não detectado — configurações IPv6 serão omitidas."
    fi

    CPU_CORES=$(nproc 2>/dev/null || echo 1)
    UNBOUND_THREADS=$(( CPU_CORES > 8 ? 8 : CPU_CORES ))

    local s=1
    while (( s < UNBOUND_THREADS )); do s=$(( s * 2 )); done
    UNBOUND_SLABS=$(( s > 8 ? 8 : s ))

    TOTAL_MEM_MB=$(awk '/^MemTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null)
    [ -n "$TOTAL_MEM_MB" ] && [ "$TOTAL_MEM_MB" -gt 0 ] || TOTAL_MEM_MB=4096

    local msg_cache=$(( TOTAL_MEM_MB * 15 / 100 ))
    [ "$msg_cache" -lt 256 ] && msg_cache=256
    [ "$msg_cache" -gt 4096 ] && msg_cache=4096
    UNBOUND_MSG_CACHE="${UNBOUND_MSG_CACHE:-${msg_cache}m}"

    local rrset_cache=$(( TOTAL_MEM_MB * 10 / 100 ))
    [ "$rrset_cache" -lt 128 ] && rrset_cache=128
    [ "$rrset_cache" -gt 2048 ] && rrset_cache=2048
    UNBOUND_RRSET_CACHE="${UNBOUND_RRSET_CACHE:-${rrset_cache}m}"

    CONNTRACK_MAX="${CONNTRACK_MAX:-$(( TOTAL_MEM_MB * 1024 / 2 ))}"
    [ "$CONNTRACK_MAX" -lt 1048576 ] && CONNTRACK_MAX=1048576
    [ "$CONNTRACK_MAX" -gt 10485760 ] && CONNTRACK_MAX=10485760
    CONNTRACK_BUCKETS="${CONNTRACK_BUCKETS:-$(( CONNTRACK_MAX / 8 ))}"

    CLIENT_NET="${CLIENT_NET:-}"
    local ipv4_cidr=""
    IPV4_PREFIX=""
    ipv4_cidr=$(ip -4 -o addr show dev "$PRIMARY_IF" | awk '/inet /{print $4; exit}')
    if [ -n "$ipv4_cidr" ]; then
        IPV4_PREFIX="${ipv4_cidr##*/}"
    fi
    [ -n "$IPV4_PREFIX" ] || IPV4_PREFIX=24
    if [ -z "$CLIENT_NET" ]; then
        if [ -n "$ipv4_cidr" ] && command -v python3 &>/dev/null; then
            CLIENT_NET=$(python3 -c "import ipaddress,sys;print(ipaddress.IPv4Network('${ipv4_cidr}',strict=False))" 2>/dev/null) || true
        fi
    fi

    info "Interface : $PRIMARY_IF"
    info "IPv4      : $ipv4_address  |  GW: $ipv4_gateway"
    if $HAS_IPV6; then
        info "IPv6      : $ipv6_address  |  GW: $ipv6_gateway  |  Prefixo: $IPV6_PREFIX"
    fi
    info "CPUs      : $CPU_CORES  |  Threads Unbound: $UNBOUND_THREADS  |  Slabs: $UNBOUND_SLABS"
    info "RAM       : ${TOTAL_MEM_MB} MB  |  MSG cache: $UNBOUND_MSG_CACHE  |  RRset: $UNBOUND_RRSET_CACHE"
    info "Conntrack : max=$CONNTRACK_MAX  buckets=$CONNTRACK_BUCKETS"
    if [ -n "$CLIENT_NET" ]; then
        info "Clients   : $CLIENT_NET"
    else
        warn "Rede de clientes não detectada (CLIENT_NET) — apenas /32 local e redes privadas serão permitidas."
    fi
}

collect_asn() {
    section "CONFIGURAÇÃO DO ASN"

    if [[ -n "$OPT_ASN" ]]; then
        [[ "$OPT_ASN" =~ ^[0-9]+$ ]] || die "ASN inválido via --asn: '$OPT_ASN'"
        ASN="$OPT_ASN"
        if [[ "$ASN" == "00000" ]]; then
            info "BGP desativado (ASN=00000)"
        else
            info "ASN definido via argumento: $ASN"
        fi
        return
    fi

    if ! tem_tty || ! command -v dialog > /dev/null 2>&1; then
        if [[ -n "${ASN_ENV:-}" && "$ASN_ENV" =~ ^[0-9]+$ ]]; then
            ASN="$ASN_ENV"
            info "ASN definido via ambiente: $ASN"
            return
        fi
        die "Sem terminal interativo para perguntar o ASN. Use --asn XXXXX, --skip-bgp ou exporte ASN_ENV=XXXXX."
    fi

    while true; do
        ASN=$(dialog --title "Configuração BGP — ASN" \
            --inputbox \
            "Insira o ASN do servidor.\n\nUse '00000' para pular a configuração BGP." \
            10 60 3>&1 1>&2 2>&3) || die "Instalação cancelada pelo usuário."

        [[ -z "$ASN" ]] && {
            dialog --title "Aviso" --msgbox "Campo vazio. Tente novamente." 8 45
            continue
        }

        [[ "$ASN" =~ ^[0-9]+$ ]] || {
            dialog --title "Erro" --msgbox "Valor '$ASN' não é numérico." 8 45
            continue
        }

        dialog --title "Confirmar ASN" \
            --yesno "ASN informado: $ASN\n\nConfirmar?" 10 50 && break
    done

    info "ASN: $ASN"
}

install_bootstrap() {
    section "DEPENDÊNCIAS INICIAIS"
    step "Instalando dialog, curl, wget, lsb-release..." \
        apt-get install -y dialog curl wget lsb-release python3 ca-certificates gnupg > /dev/null 2>&1
}

# =============================================================================
# SEÇÃO 2 — CONFIGURAÇÕES DE REDE E REPOSITÓRIOS
# =============================================================================

configure_loopbacks() {
    section "INTERFACES DE LOOPBACK"
    backup_file "/etc/network/interfaces.d/loopback.conf"

    cat > /etc/network/interfaces.d/loopback.conf << EOF
# Loopback aliases para serviço DNS — gerado por dns-recursivo.sh v${VERSION}
auto lo:0
iface lo:0 inet static
    address ${DNS_LO_IPV4_1}/32

auto lo:1
iface lo:1 inet static
    address ${DNS_LO_IPV4_2}/32
EOF

    if $HAS_IPV6; then
        cat >> /etc/network/interfaces.d/loopback.conf << EOF

# IPv6 loopbacks
iface lo inet6 static
    address ${DNS_LO_IPV6_1}/128
    address ${DNS_LO_IPV6_2}/128
EOF
    fi

    if $HAS_IPV6; then
        step_soft "Ativando loopbacks IPv6..." \
            bash -c "ip -6 addr replace ${DNS_LO_IPV6_1}/128 dev lo; ip -6 addr replace ${DNS_LO_IPV6_2}/128 dev lo"
    fi

    step_soft "Subindo lo:0..." ifup lo:0 2>/dev/null
    step_soft "Subindo lo:1..." ifup lo:1 2>/dev/null

    # ifupdown pode nao estar ativo (ex.: WSL/cloud-init); garantir os IPs
    # diretamente no kernel para o Unbound conseguir fazer bind.
    step_soft "Ativando loopbacks IPv4..." \
        bash -c "ip addr replace ${DNS_LO_IPV4_1}/32 dev lo; ip addr replace ${DNS_LO_IPV4_2}/32 dev lo"

    for ip in "$DNS_LO_IPV4_1" "$DNS_LO_IPV4_2"; do
        if ip addr show lo | grep -q "$ip"; then
            ok "Loopback $ip ativo"
        else
            warn "Loopback $ip não detectado — será ativado no próximo boot"
        fi
    done
}

configure_repos() {
    section "REPOSITÓRIOS EXTRAS (FRR UPSTREAM)"
    local codename
    codename=$(lsb_release -sc 2>/dev/null || echo "trixie")

    step "Importando chave GPG do FRRouting..." \
        bash -c "curl -fsSL https://deb.frrouting.org/frr/keys.gpg \
            | tee /usr/share/keyrings/frrouting.gpg > /dev/null"

    step "Adicionando repositório FRR (${codename} frr-stable)..." \
        bash -c "echo 'deb [signed-by=/usr/share/keyrings/frrouting.gpg] \
https://deb.frrouting.org/frr ${codename} frr-stable' \
            > /etc/apt/sources.list.d/frr.list"
}

configure_kernel() {
    section "PARÂMETROS DE KERNEL (SYSCTL)"

    cat > /etc/sysctl.d/99-isp-tuning.conf << SYSCTL
# ISP Tuning — dns-recursivo.sh
vm.swappiness=10
vm.vfs_cache_pressure=50

net.core.rmem_max=2147483647
net.core.wmem_max=2147483647
net.ipv4.tcp_rmem=4096 87380 2147483647
net.ipv4.tcp_wmem=4096 65536 2147483647

# nf_conntrack_buckets e somente-leitura via sysctl; o tamanho inicial da
# tabela (buckets) vem do parametro de modulo hashsize no proximo boot.
net.netfilter.nf_conntrack_max=${CONNTRACK_MAX}

net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1

net.ipv4.conf.all.rp_filter=1
net.ipv4.conf.default.rp_filter=1
net.ipv4.conf.all.accept_redirects=0
net.ipv6.conf.all.accept_redirects=0
net.ipv4.conf.all.send_redirects=0
SYSCTL

    mkdir -p /etc/modules-load.d /etc/modprobe.d
    local mod_conf="/etc/modules-load.d/conntrack.conf"
    if ! grep -q "^nf_conntrack$" "$mod_conf" 2>/dev/null; then
        echo "nf_conntrack" >> "$mod_conf"
    fi
    printf 'options nf_conntrack hashsize=%s\n' "$CONNTRACK_BUCKETS" \
        > /etc/modprobe.d/setup-conntrack.conf

    step "Carregando nf_conntrack..." modprobe nf_conntrack
    step "Aplicando sysctl (sysctl --system)..." bash -c 'sysctl --system > /dev/null 2>&1'
}

configure_grub() {
    if [[ "${DISABLE_APPARMOR:-0}" != "1" ]]; then
        info "AppArmor mantido ativo (defina DISABLE_APPARMOR=1 apenas se necessario)."
        return 0
    fi

    section "GRUB — DESATIVAR APPARMOR (DISABLE_APPARMOR=1)"

    mkdir -p /etc/default/grub.d
    cat > /etc/default/grub.d/99-apparmor-off.cfg << 'GRUB'
# Desativa AppArmor — dns-recursivo.sh (DISABLE_APPARMOR=1)
GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT apparmor=0"
GRUB

    step "Atualizando GRUB..." bash -c "update-grub > /dev/null 2>&1"
}

update_system() {
    section "ATUALIZAÇÃO DO SISTEMA"
    step "Atualizando listas do APT..." apt-get update > /dev/null 2>&1
    step "Aplicando pacotes atualizados..." apt-get dist-upgrade -y > /dev/null 2>&1
}

install_packages() {
    section "INSTALAÇÃO DE PACOTES"

    local pacotes=(
        unbound irqbalance bash-completion ntpsec curl gnupg rsync
        dnsutils bind9-dnsutils dnstop ethtool net-tools frr frr-doc
        frr-pythontools frr-rpki-rtrlib python3
    )

    for pacote in "${pacotes[@]}"; do
        _log STEP "Pacote: $pacote"
        if dpkg -s "$pacote" > /dev/null 2>&1; then
            _log SKIP
        else
            if apt-get install -y "$pacote" >> "$LOG_FILE" 2>&1; then
                _log PASS
            else
                _log WARN
            fi
        fi
    done

    step "Habilitando irqbalance..." systemctl enable irqbalance > /dev/null 2>&1
}

configure_ntp() {
    section "CONFIGURAÇÃO DE HORA (NTPSEC)"

    # Se o modulo NTPSEC ja configurou o arquivo, nao sobrescrever: ele tem
    # ACLs por rede e opcoes que este fallback nao conhece.
    if [[ -f /etc/ntpsec/ntp.conf ]] && grep -q '^# >>> NTPSEC START' /etc/ntpsec/ntp.conf; then
        info "Configuração do NTPsec gerenciada pelo módulo NTPSEC preservada."
    else
        backup_file "/etc/ntpsec/ntp.conf"

        cat > /etc/ntpsec/ntp.conf << 'NTP'
# Configuração NTPsec de fallback para o DNS recursivo
driftfile /var/lib/ntpsec/ntp.drift
leapfile /usr/share/zoneinfo/leap-seconds.list

server a.st1.ntp.br iburst
server b.st1.ntp.br iburst
server c.st1.ntp.br iburst
server d.st1.ntp.br iburst
server 200.160.7.186 iburst

restrict default kod nomodify nopeer noquery limited
restrict 127.0.0.1
restrict ::1
NTP
    fi

    step "Habilitando NTPsec no boot..." systemctl enable ntpsec
    step "Reiniciando NTPsec..." systemctl restart ntpsec
}

# =============================================================================
# SEÇÃO 3 — SERVIÇOS (UNBOUND, BLOCKLIST, BGP)
# =============================================================================

# Escreve um fragmento numerado em $UNBOUND_CONF_DIR, com backup do anterior.
write_unbound_fragment() {
    local nome="$1"
    local destino="${UNBOUND_CONF_DIR}/${nome}"
    backup_file "$destino"
    cat > "$destino"
    chmod 644 "$destino"
}

configure_unbound() {
    section "UNBOUND — CONFIGURAÇÃO"

    : "${UNBOUND_MSG_CACHE:=512m}" "${UNBOUND_RRSET_CACHE:=384m}"
    local client_net_acl=""
    if [ -n "$CLIENT_NET" ]; then
        client_net_acl="    access-control: ${CLIENT_NET}          allow
"
    fi

    mkdir -p "$UNBOUND_CONF_DIR" /var/log/unbound /var/lib/unbound
    touch /var/log/unbound/unbound.log /etc/unbound/bloqueio.conf
    chown -R unbound:unbound /var/log/unbound/ /var/lib/unbound/

    # Migração: remove o arquivo monolítico gerado por versões anteriores.
    local legado="${UNBOUND_CONF_DIR}/setup.conf"
    if [[ -f "$legado" ]]; then
        backup_file "$legado"
        rm -f "$legado"
        info "Configuração monolítica antiga removida: $legado (backup em $BACKUP_DIR)"
    fi

    step "Baixando root hints (HTTPS)..." \
        wget -q -O /etc/unbound/named.cache https://www.internic.net/domain/named.cache

    cat > /etc/logrotate.d/unbound << 'LOGROTATE'
/var/log/unbound/unbound.log {
    weekly
    missingok
    rotate 4
    compress
    notifempty
    create 640 unbound unbound
    postrotate
        systemctl kill -s HUP unbound.service 2>/dev/null || true
    endscript
}
LOGROTATE

    local iface_ipv6="" outgoing_ipv6="" acl_ipv6="" do_ip6="no"
    if $HAS_IPV6; then
        do_ip6="yes"
        iface_ipv6="
    interface: ::1
    interface: ${DNS_LO_IPV6_1}
    interface: ${DNS_LO_IPV6_2}"
        outgoing_ipv6="
    outgoing-interface: ${ipv6_address}"
        acl_ipv6="
    access-control: ::1/128 allow
    access-control: ${DNS_LO_IPV6_1}/128 allow
    access-control: ${DNS_LO_IPV6_2}/128 allow
    access-control: ${IPV6_PREFIX} allow
    access-control: ::/0 refuse"
    fi

    write_unbound_fragment "10-network.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 10-network.conf - interfaces, protocolos e interface de saida
# =============================================================================
server:
    interface: 127.0.0.1
    interface: ${DNS_LO_IPV4_1}
    interface: ${DNS_LO_IPV4_2}${iface_ipv6}
    interface-automatic: no

    outgoing-interface: ${ipv4_address}${outgoing_ipv6}

    do-ip4: yes
    do-ip6: ${do_ip6}
    do-udp: yes
    do-tcp: yes
    deny-any: yes
EOF

    write_unbound_fragment "20-acl.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 20-acl.conf - controle de acesso as consultas
# =============================================================================
server:
    access-control: 127.0.0.1/32        allow
    access-control: ${DNS_LO_IPV4_1}/32 allow
    access-control: ${DNS_LO_IPV4_2}/32 allow
    access-control: ${ipv4_address}/${IPV4_PREFIX} allow
    access-control: 100.64.0.0/10       allow
    access-control: 192.168.0.0/16      allow
    access-control: 172.16.0.0/12       allow
    access-control: 10.0.0.0/8          allow
${client_net_acl}    access-control: 0.0.0.0/0           refuse${acl_ipv6}
EOF

    write_unbound_fragment "30-performance.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 30-performance.conf - threads, sockets, buffers e caches
# =============================================================================
server:
    num-threads: ${UNBOUND_THREADS}

    outgoing-range: 8192
    outgoing-num-tcp: 1024
    incoming-num-tcp: 2048
    so-rcvbuf: 4m
    so-sndbuf: 4m

    edns-buffer-size: 1232
    msg-cache-size: ${UNBOUND_MSG_CACHE}
    msg-cache-slabs: ${UNBOUND_SLABS}
    num-queries-per-thread: 4096
    rrset-cache-size: ${UNBOUND_RRSET_CACHE}
    rrset-cache-slabs: ${UNBOUND_SLABS}
    infra-cache-slabs: ${UNBOUND_SLABS}
    key-cache-slabs: ${UNBOUND_SLABS}
EOF

    write_unbound_fragment "40-logging.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 40-logging.conf - logs e estatisticas
# =============================================================================
server:
    verbosity: 1
    logfile: "/var/log/unbound/unbound.log"
    use-syslog: no
    log-time-ascii: yes
    log-queries: no
    statistics-interval: 0
    statistics-cumulative: no
    extended-statistics: yes
EOF

    write_unbound_fragment "50-paths.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 50-paths.conf - chroot, usuario, diretorios e root hints
# =============================================================================
server:
    chroot: ""
    username: "unbound"
    directory: "/etc/unbound"
    pidfile: "/var/run/unbound.pid"
    root-hints: "/etc/unbound/named.cache"
EOF

    write_unbound_fragment "60-dnssec.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 60-dnssec.conf - validacao DNSSEC
# =============================================================================
server:
    module-config: "respip validator iterator"
    val-clean-additional: yes
    val-log-level: 1
EOF

    write_unbound_fragment "70-resolver.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 70-resolver.conf - comportamento do resolvedor
# =============================================================================
server:
    hide-identity: yes
    hide-version: yes
    unwanted-reply-threshold: 10000000
    prefetch: yes
    prefetch-key: yes
    rrset-roundrobin: yes
    minimal-responses: yes
EOF

    write_unbound_fragment "80-blocklist.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 80-blocklist.conf - include da blocklist local
# =============================================================================
server:
    include: /etc/unbound/bloqueio.conf
EOF

    write_unbound_fragment "90-auth-zone-root.conf" << EOF
# =============================================================================
# Gerenciado por dns-recursivo.sh - nao edite manualmente
# 90-auth-zone-root.conf - zona autoritativa da raiz (AXFR/IXFR)
# =============================================================================
auth-zone:
    name: "."
    master: "b.root-servers.net"
    master: "c.root-servers.net"
    master: "f.root-servers.net"
    master: "g.root-servers.net"
    master: "k.root-servers.net"
    master: "lax.xfr.dns.icann.org"
    master: "iad.xfr.dns.icann.org"
    fallback-enabled: yes
    for-downstream: no
    for-upstream: yes
    zonefile: "/var/lib/unbound/root.zone"
EOF

    if ! step "Validando configuração do Unbound..." unbound-checkconf; then
        die "unbound-checkconf reprovou a configuração gerada. O serviço não foi reiniciado."
    fi

    step "Habilitando Unbound..." systemctl enable unbound > /dev/null 2>&1
    step "Iniciando Unbound..." systemctl restart unbound
}

configure_resolv() {
    section "RESOLV.CONF — PERSISTÊNCIA"
    backup_file "/etc/resolv.conf"
    rm -f /etc/resolv.conf

    {
        echo "# Gerenciado por dns-recursivo.sh"
        echo "nameserver 127.0.0.1"
        if $HAS_IPV6; then echo "nameserver ::1"; fi
        echo "options edns0 trust-ad"
    } > /etc/resolv.conf

    if [[ -f /etc/dhcp/dhclient.conf ]]; then
        if ! grep -q "supersede domain-name-servers" /etc/dhcp/dhclient.conf; then
            echo 'supersede domain-name-servers 127.0.0.1;' >> /etc/dhcp/dhclient.conf
        fi
    fi
}

configure_bgp() {
    section "BGP — FRR 10.x"

    if [[ "$ASN" == "00000" ]]; then
        info "ASN '00000' — configuração BGP ignorada."
        return 0
    fi

    backup_file "/etc/frr/frr.conf"
    backup_file "/etc/frr/daemons"

    local rpki_bloco=""
    rpki_bloco=$(mktemp)
    extrair_bloco_rpki /etc/frr/frr.conf > "$rpki_bloco"

    sed -i 's/^bgpd=no$/bgpd=yes/' /etc/frr/daemons

    if ! grep -q "^vtysh_enable=yes" /etc/frr/daemons; then
        sed -i 's/^vtysh_enable=no$/vtysh_enable=yes/' /etc/frr/daemons \
            || echo "vtysh_enable=yes" >> /etc/frr/daemons
    fi

    local tmp_frr
    tmp_frr=$(mktemp)

    local v6_neighbor="" v6_af="" v6_prefix_lists=""
    if $HAS_IPV6; then
        v6_neighbor=" neighbor ${ipv6_gateway} remote-as ${ASN}
 neighbor ${ipv6_gateway} description IBGP-V6
 !"
        v6_af="
 !
 address-family ipv6 unicast
  redistribute kernel
  redistribute connected
  redistribute static
  neighbor ${ipv6_gateway} activate
  neighbor ${ipv6_gateway} prefix-list IBGP-V6-IN in
  neighbor ${ipv6_gateway} prefix-list IBGP-V6-OUT out
 exit-address-family"

        v6_prefix_lists="
!
ipv6 prefix-list IBGP-V6-IN seq 10 deny any
ipv6 prefix-list IBGP-V6-OUT seq 10 permit ${DNS_LO_IPV6_1}/128 le 128
ipv6 prefix-list IBGP-V6-OUT seq 20 permit ${DNS_LO_IPV6_2}/128 le 128
ipv6 prefix-list IBGP-V6-OUT seq 999 deny any"
    fi

    cat > "$tmp_frr" << FRRCONF
!
! Gerado por dns-recursivo.sh v${VERSION}
!
router bgp ${ASN}
 bgp router-id ${ipv4_address}
 no bgp ebgp-requires-policy
 neighbor ${ipv4_gateway} remote-as ${ASN}
 neighbor ${ipv4_gateway} description IBGP-V4
 !
${v6_neighbor}
 address-family ipv4 unicast
  redistribute kernel
  redistribute connected
  redistribute static
  neighbor ${ipv4_gateway} prefix-list IBGP-V4-IN in
  neighbor ${ipv4_gateway} prefix-list IBGP-V4-OUT out
 exit-address-family${v6_af}
exit
!
ip prefix-list IBGP-V4-IN seq 10 deny any
ip prefix-list IBGP-V4-OUT seq 10 permit ${DNS_LO_IPV4_1}/32 le 32
ip prefix-list IBGP-V4-OUT seq 20 permit ${DNS_LO_IPV4_2}/32 le 32
ip prefix-list IBGP-V4-OUT seq 999 deny any${v6_prefix_lists}
!
end
FRRCONF

    if [[ -s "$rpki_bloco" ]]; then
        local tmp_com_rpki
        tmp_com_rpki=$(mktemp)
        awk -v blk="$rpki_bloco" '
            { linhas[++n] = $0 }
            END {
                ultimo = 0
                for (i = 1; i <= n; i++) if (linhas[i] == "end") ultimo = i
                if (ultimo == 0) ultimo = n + 1
                for (i = 1; i < ultimo; i++) print linhas[i]
                while ((getline linha < blk) > 0) print linha
                close(blk)
                for (i = ultimo; i <= n; i++) print linhas[i]
            }
        ' "$tmp_frr" > "$tmp_com_rpki"
        mv "$tmp_com_rpki" "$tmp_frr"
        info "Bloco RPKI/ROV existente preservado no frr.conf."
    fi

    step "Escrevendo frr.conf..." bash -c "cat '$tmp_frr' > /etc/frr/frr.conf"
    rm -f "$tmp_frr" "$rpki_bloco"

    step "Reiniciando FRR..." systemctl restart frr.service
    step "Habilitando FRR no boot..." systemctl enable frr.service
}

# =============================================================================
# SEÇÃO 4 — VERIFICAÇÃO FINAL E REBOOT
# =============================================================================

check_services() {
    section "VERIFICAÇÃO FINAL DE SERVIÇOS"

    local all_ok=true
    local services=(unbound ntpsec irqbalance)
    [[ "$ASN" != "00000" ]] && services+=(frr)

    printf "  %-25s %-10s %s\n" "SERVIÇO" "STATUS" "PID"
    printf "  %s\n" "$(printf '─%.0s' {1..50})"

    for svc in "${services[@]}"; do
        local status pid
        status=$(systemctl is-active "$svc" 2>/dev/null || echo "inativo")
        pid=$(systemctl show "$svc" --property=MainPID --value 2>/dev/null || echo "-")
        if [[ "$status" == "active" ]]; then
            printf "  %-25s ${GREEN}%-10s${RESET} %s\n" "$svc" "$status" "$pid"
        else
            printf "  %-25s ${RED}%-10s${RESET} %s\n" "$svc" "$status" "-"
            all_ok=false
        fi
    done

    printf "\n"
    _log STEP "Teste DNS (dig @127.0.0.1 google.com)..."
    if dig +short +time=3 @127.0.0.1 google.com A > /dev/null 2>&1; then
        _log PASS
    else
        _log WARN
        warn "DNS não está respondendo ainda — aguarde alguns segundos."
    fi


    printf "\n"
    info "Log completo de instalação: ${LOG_FILE}"
    info "Backups dos arquivos originais: ${BACKUP_DIR}"

    if ! $all_ok; then
        warn "Serviço(s) inativo(s). Diagnóstico: journalctl -xe --no-pager | tail -50"
    fi
}

do_reboot() {
    section "FINALIZAÇÃO"
    if ! $OPT_REBOOT; then
        info "Reinicio automatico desativado (padrao). Use --reboot para habilitar."
        return 0
    fi
    if (( STEP_FAILURES > 0 )); then
        warn "$STEP_FAILURES etapa(s) falharam — reboot cancelado. Corrija os erros antes de reiniciar."
        return 1
    fi
    info "O sistema será reiniciado em 10 segundos para aplicar os parâmetros de kernel e rede."
    info "Pressione Ctrl+C para cancelar o reboot."
    sleep 10
    reboot
}

# =============================================================================
# MAIN — FLUXO PRINCIPAL
# =============================================================================

main() {
    parse_args "$@"
    mkdir -p "$(dirname "$LOG_FILE")"
    touch "$LOG_FILE"

    printf '\n%s%s' "$BOLD" "$CYAN"
    printf "╔══════════════════════════════════════════════════════╗\n"
    printf "║  Setup ISP — Unbound + FRR  │  Debian 13 Trixie     ║\n"
    printf "║  Versão %-44s║\n" "${VERSION}"
    printf "╚══════════════════════════════════════════════════════╝\n"
    printf '%s\n' "$RESET"

    info "Log: $LOG_FILE"

    check_root
    check_debian_trixie
    init_backup
    install_bootstrap
    collect_network_info
    collect_asn

    configure_loopbacks
    configure_repos
    configure_kernel
    configure_grub
    update_system
    install_packages
    configure_ntp
    configure_unbound
    configure_resolv
    configure_bgp

    check_services
    do_reboot
}

main "$@"
#!/bin/bash
# scripts/services/dns-reverso.sh — DNS reverso (BIND9) com blocos IPv4 alinhados e zona IPv6 /32
# Autor: Gledsom Oliveira
# Refatorado para o padrao modular Setup Server.
#
# Uso: bash scripts/services/dns-reverso.sh
# Tambem disponivel no menu SERVICOS > DNS REVERSO do setup_server.sh.
#
# Variaveis opcionais:
#   ASN, DOMINIO, BLOCO, IPV6  -> pre-enchem os prompts
#   PRIMARY_IF                 -> interface usada para detectar IPv4/IPv6 local
#   REV_DIR, NAMED_CONF_LOCAL  -> destino das zonas e arquivo de zonas locais
#   CONNTRACK_MAX, CONNTRACK_BUCKETS, BACKUP_DIR (via lib/common.sh)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

REV_DIR="${REV_DIR:-/var/cache/bind/rev}"
NAMED_CONF_LOCAL="${NAMED_CONF_LOCAL:-/etc/bind/named.conf.local}"
MARK_START="# >>> DNS REVERSO START"
MARK_END="# <<< DNS REVERSO END"
CANCELADO=0

PACOTES=(
    sudo curl wget whois ipv6calc dialog bash-completion
    openntpd lsb-release gnupg rsync host dnsutils ethtool
    bind9-dnsutils dnstop net-tools irqbalance python3 bind9 bind9-utils
)

# -----------------------------------------------------------------------------
# Helpers puros (testaveis)
# -----------------------------------------------------------------------------

# Retorna: <octeto_inicial> <octeto_final> <prefixo> <CIDR>
# O bloco e alinhado para baixo: IP .243 com 4 zonas => .240-.243 (/22).
calcular_bloco_ipv4() {
    local ip="$1" n="$2" a b c inicio fim prefixo

    IFS='.' read -r a b c _ <<< "$ip"
    a=$((10#$a))
    b=$((10#$b))
    c=$((10#$c))

    inicio=$(( c - c % n ))
    fim=$(( inicio + n - 1 ))

    case "$n" in
        1)  prefixo=24 ;;
        2)  prefixo=23 ;;
        4)  prefixo=22 ;;
        8)  prefixo=21 ;;
        16) prefixo=20 ;;
        32) prefixo=19 ;;
        *)  return 1 ;;
    esac

    printf '%s %s %s %s.%s.%s.0/%s\n' \
        "$inicio" "$fim" "$prefixo" "$a" "$b" "$inicio" "$prefixo"
}

# Nibbles IPv6 (menos significativo primeiro), sem o sufixo ip6.arpa.
nibbles_ipv6() {
    python3 - "$1" <<'PY'
import ipaddress, sys
endereco = ipaddress.IPv6Address(sys.argv[1])
print('.'.join(reversed(endereco.exploded.replace(':', ''))))
PY
}

# Zona reversa /32 correspondente ao IPv6 informado.
zona_ipv6() {
    python3 - "$1" <<'PY'
import ipaddress, sys
rede = ipaddress.IPv6Network(f"{sys.argv[1]}/32", strict=False)
print('.'.join(reversed(rede.network_address.exploded.replace(':', ''))) + '.ip6.arpa')
PY
}

proximo_serial() {
    local arquivo="$1" atual base
    base="$(date +%Y%m%d)00"

    if [ -f "$arquivo" ]; then
        atual=$(awk '/; serial/ {gsub(/;.*/, "", $1); print $1; exit}' "$arquivo")
        atual="${atual//[^0-9]/}"
        if [[ "$atual" =~ ^[0-9]+$ ]] && (( atual >= base )); then
            printf '%s' "$((atual + 1))"
            return 0
        fi
    fi

    printf '%s' "$base"
}

validar_ipv6() {
    python3 - "$1" <<'PY'
import ipaddress, sys
try:
    ipaddress.IPv6Address(sys.argv[1])
except ValueError:
    sys.exit(1)
PY
}

# -----------------------------------------------------------------------------
# Interacao
# -----------------------------------------------------------------------------

pedir_asn() {
    local asn asn_dec
    while true; do
        asn=$(dialog --title "DNS Reverso :: ASN" \
            --inputbox "Digite o ASN (ex.: 267456):" 10 60 "${ASN:-}" \
            3>&1 1>&2 2>&3) || { warn "Prompt de ASN cancelado"; CANCELADO=1; return 0; }

        if [[ "$asn" =~ ^[0-9]+$ ]] && (( ${#asn} <= 10 )); then
            asn_dec=$((10#$asn))
            if (( asn_dec >= 1 && asn_dec <= 4294967295 )); then
                printf '%s' "$asn"
                return 0
            fi
        fi

        dialog --title "ASN invalido" \
            --msgbox "Use um numero entre 1 e 4294967295." 8 50 || true
    done
}

pedir_dominio() {
    local dominio
    while true; do
        dominio=$(dialog --title "DNS Reverso :: Dominio" \
            --inputbox "Dominio para os PTRs (ex.: provedor.com.br):" 10 60 "${DOMINIO:-}" \
            3>&1 1>&2 2>&3) || { warn "Prompt de dominio cancelado"; CANCELADO=1; return 0; }

        if [[ -n "$dominio" && "$dominio" =~ ^[A-Za-z0-9.-]+$ ]]; then
            printf '%s' "${dominio%.}"
            return 0
        fi

        dialog --title "Dominio invalido" \
            --msgbox "Informe um dominio valido (ex.: provedor.com.br)." 8 50 || true
    done
}

pedir_bloco() {
    local blocos padrao="${BLOCO:-4}"

    case "$padrao" in
        1|2|4|8|16|32) ;;
        *) padrao=4 ;;
    esac

    blocos=$(dialog --title "DNS Reverso :: Bloco IPv4" \
        --radiolist "Quantas zonas /24 criar?" 18 64 6 \
        "1"  "/24  - 1 zona"   "$([ "$padrao" = 1 ] && printf ON || printf OFF)" \
        "2"  "/23  - 2 zonas"  "$([ "$padrao" = 2 ] && printf ON || printf OFF)" \
        "4"  "/22  - 4 zonas"  "$([ "$padrao" = 4 ] && printf ON || printf OFF)" \
        "8"  "/21  - 8 zonas"  "$([ "$padrao" = 8 ] && printf ON || printf OFF)" \
        "16" "/20  - 16 zonas" "$([ "$padrao" = 16 ] && printf ON || printf OFF)" \
        "32" "/19  - 32 zonas" "$([ "$padrao" = 32 ] && printf ON || printf OFF)" \
        3>&1 1>&2 2>&3) || { warn "Prompt de bloco cancelado"; CANCELADO=1; return 0; }

    printf '%s' "$blocos"
}

pedir_ipv6() {
    local ipv6
    while true; do
        ipv6=$(dialog --title "DNS Reverso :: IPv6" \
            --inputbox "Endereco IPv6 para a zona /32:" 10 68 "${IPV6:-}" \
            3>&1 1>&2 2>&3) || { warn "Prompt de IPv6 cancelado"; CANCELADO=1; return 0; }

        if [ -n "$ipv6" ] && validar_ipv6 "$ipv6"; then
            printf '%s' "$ipv6"
            return 0
        fi

        dialog --title "IPv6 invalido" \
            --msgbox "Informe um endereco IPv6 valido." 8 50 || true
    done
}

# -----------------------------------------------------------------------------
# Provisionamento
# -----------------------------------------------------------------------------

check_root

section "DNS REVERSO :: dependencias"
for pacote in "${PACOTES[@]}"; do
    printf '  -> %-20s' "$pacote"
    if dpkg -s "$pacote" > /dev/null 2>&1; then
        printf '%sJA INSTALADO%s\n' "$GREEN" "$RESET"
    else
        if apt-get install -y "$pacote" > /dev/null 2>&1; then
            ok "instalado"
        else
            die "Falha ao instalar $pacote"
        fi
    fi
done

section "DNS REVERSO :: parametros"
PRIMARY_IF="${PRIMARY_IF:-$(ip route show default 2>/dev/null | awk '/default/ {print $5; exit}')}"
if [ -z "$PRIMARY_IF" ]; then
    PRIMARY_IF=$(ip -4 -o addr show 2>/dev/null | awk '$2 != "lo:" {gsub(":", "", $2); print $2; exit}')
fi
[ -n "$PRIMARY_IF" ] || die "Nao foi possivel detectar a interface principal (use PRIMARY_IF=...)"

IPV4_LOCAL=$(ip -4 -o addr show dev "$PRIMARY_IF" | awk '/inet / {split($4, a, "/"); print a[1]; exit}')
[ -n "$IPV4_LOCAL" ] || die "Nao foi possivel detectar IPv4 em $PRIMARY_IF"
IPV6_LOCAL=$(ip -6 -o addr show dev "$PRIMARY_IF" scope global | awk '/inet6/ {split($4, a, "/"); print a[1]; exit}')

info "Interface detectada: $PRIMARY_IF ($IPV4_LOCAL)"

ASN=$(pedir_asn)
DOMINIO=$(pedir_dominio)
BLOCO=$(pedir_bloco)
IPV6="${IPV6:-$IPV6_LOCAL}"
IPV6=$(pedir_ipv6)

if [ "$CANCELADO" -eq 1 ]; then
    warn "Configuracao cancelada pelo usuario; nenhuma zona foi alterada"
    exit 0
fi

read -r C_INI C_FIM PREFIXO CIDR <<< "$(calcular_bloco_ipv4 "$IPV4_LOCAL" "$BLOCO")"

info "ASN     : AS$ASN"
info "Dominio : $DOMINIO"
info "IPv4    : $CIDR (prefixo /$PREFIXO, $BLOCO zonas /24: .$C_INI a .$C_FIM)"
info "IPv6    : $IPV6 -> $(zona_ipv6 "$IPV6")"

section "DNS REVERSO :: kernel"
CONNTRACK_MAX="${CONNTRACK_MAX:-10000000}"
CONNTRACK_BUCKETS="${CONNTRACK_BUCKETS:-1592000}"

mkdir -p /etc/modules-load.d /etc/modprobe.d
if ! grep -q '^nf_conntrack$' /etc/modules-load.d/conntrack.conf 2>/dev/null; then
    echo "nf_conntrack" >> /etc/modules-load.d/conntrack.conf
fi
# nf_conntrack_buckets e parametro de modulo (read-only via sysctl em runtime).
printf 'options nf_conntrack buckets=%s\n' "$CONNTRACK_BUCKETS" \
    > /etc/modprobe.d/setup-conntrack.conf

cat <<EOF > /etc/sysctl.d/99-custom-net.conf
vm.swappiness=10
vm.vfs_cache_pressure=158
net.core.rmem_max=2147483647
net.core.wmem_max=2147483647
net.ipv4.tcp_rmem=4096 87380 2147483647
net.ipv4.tcp_wmem=4096 65536 2147483647
net.netfilter.nf_conntrack_max=${CONNTRACK_MAX}
net.ipv4.ip_forward=1
net.ipv6.conf.all.forwarding=1
EOF

modprobe nf_conntrack 2>/dev/null || true
if sysctl --system > /dev/null 2>&1; then
    ok "sysctl aplicado (conntrack_max=$CONNTRACK_MAX, buckets=$CONNTRACK_BUCKETS)"
else
    warn "sysctl --system retornou erro; verifique /etc/sysctl.d/99-custom-net.conf"
fi

section "DNS REVERSO :: hora (NTP.br)"
cat <<'EOF' > /etc/openntpd/ntpd.conf
servers a.st1.ntp.br
servers gps.ntp.br
servers 200.160.7.186
servers 200.160.7.193
servers 2001:12ff:0:7::186
servers 2001:12ff:0:7::193
EOF
echo "America/Fortaleza" > /etc/timezone
dpkg-reconfigure -f noninteractive tzdata > /dev/null 2>&1 || true
if systemctl enable --now openntpd > /dev/null 2>&1; then
    ok "NTP sincronizado (America/Fortaleza)"
else
    warn "openntpd nao iniciou; verifique systemctl status openntpd"
fi

section "DNS REVERSO :: diretorios e backup"
mkdir -p "$REV_DIR"
mkdir -p "$BACKUP_DIR"
if [ ! -f "$BACKUP_DIR/named.conf.local.bak" ] && [ -f "$NAMED_CONF_LOCAL" ]; then
    cp -a "$NAMED_CONF_LOCAL" "$BACKUP_DIR/named.conf.local.bak"
    info "Backup de $NAMED_CONF_LOCAL salvo"
fi
touch "$NAMED_CONF_LOCAL"

section "DNS REVERSO :: zonas IPv4"
IFS='.' read -r A B _ <<< "$IPV4_LOCAL"
A=$((10#$A))
B=$((10#$B))

ZONAS=()
for (( c = C_INI; c <= C_FIM; c++ )); do
    zona="$c.$B.$A.in-addr.arpa"
    arquivo="$REV_DIR/AS${ASN}-ipv4-${A}.${B}.${c}.rev"
    serial=$(proximo_serial "$arquivo")

    cat <<EOF > "$arquivo"
\$ORIGIN .
\$TTL 86400
$zona IN SOA ns1.$DOMINIO. admin.$DOMINIO. (
    $serial ; serial
    14400 ; refresh
    3600  ; retry
    2419200 ; expire
    300 ; minimum
)
    NS ns1.$DOMINIO.
    NS ns2.$DOMINIO.

\$ORIGIN $zona.
\$GENERATE 0-255 \$ PTR $A-$B-$c-\$.$DOMINIO.
EOF
    ZONAS+=("$zona|$arquivo")
    ok "$zona"
done

section "DNS REVERSO :: zona IPv6 /32"
zona6=$(zona_ipv6 "$IPV6")
arquivo6="$REV_DIR/AS${ASN}-ipv6.rev"
serial6=$(proximo_serial "$arquivo6")
nibbles6="$(nibbles_ipv6 "$IPV6").ip6.arpa"

cat <<EOF > "$arquivo6"
\$ORIGIN .
\$TTL 3600
$zona6 IN SOA ns1.$DOMINIO. admin.$DOMINIO. (
    $serial6 ; serial
    14400 ; refresh
    3600  ; retry
    2419200 ; expire
    300 ; minimum
)
    NS ns1.$DOMINIO.
    NS ns2.$DOMINIO.

$nibbles6. PTR ns1.$DOMINIO.
EOF
ZONAS+=("$zona6|$arquivo6")
ok "$zona6"

section "DNS REVERSO :: named.conf.local"
tmp_conf=$(mktemp)
awk -v ini="$MARK_START" -v fim="$MARK_END" '
    index($0, ini) == 1 { dentro = 1; next }
    index($0, fim) == 1 { dentro = 0; next }
    !dentro { print }
' "$NAMED_CONF_LOCAL" > "$tmp_conf"

{
    printf '%s (ASN %s, gerado em %s)\n' "$MARK_START" "$ASN" "$(date '+%Y-%m-%d %H:%M:%S')"
    for entrada in "${ZONAS[@]}"; do
        zona="${entrada%%|*}"
        arquivo="${entrada##*|}"
        printf 'zone "%s" {\n    type master;\n    file "%s";\n};\n\n' "$zona" "$arquivo"
    done
    printf '%s\n' "$MARK_END"
} >> "$tmp_conf"

cat "$tmp_conf" > "$NAMED_CONF_LOCAL"
rm -f "$tmp_conf"
ok "zonas registradas entre os marcadores"

section "DNS REVERSO :: validacao"
chown -R bind:bind "$REV_DIR"
[ ! -L /etc/bind/master-rev ] && ln -s "$REV_DIR" /etc/bind/master-rev

if ! named-checkconf; then
    die "named-checkconf falhou — serviço nao sera reiniciado"
fi
ok "named-checkconf"

for entrada in "${ZONAS[@]}"; do
    zona="${entrada%%|*}"
    arquivo="${entrada##*|}"
    if ! named-checkzone "$zona" "$arquivo" > /dev/null 2>&1; then
        die "named-checkzone falhou para $zona"
    fi
    ok "$zona"
done

section "DNS REVERSO :: finalizacao"
systemctl enable bind9 > /dev/null 2>&1 || true
systemctl restart bind9
ok "bind9 ativo ($(systemctl is-active bind9 2>/dev/null))"

printf '\n'
info "Domínio   : $DOMINIO"
info "ASN       : AS$ASN (prefixo dos arquivos)"
info "Bloco IPv4: $CIDR -> ${#ZONAS[@]} zonas (1 IPv6 + $BLOCO IPv4)"
info "Arquivos  : $REV_DIR/AS${ASN}-*"
info "Backup    : $BACKUP_DIR/named.conf.local.bak"

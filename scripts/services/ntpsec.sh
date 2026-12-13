#!/bin/bash
# scripts/services/ntpsec.sh — Servidor NTPsec (UDP/123) com ACL por CIDR
# Autor: Gledsom Oliveira
# Uso: [NTPSEC_IPV4_PUBLIC=200.0.0.0/24] [NTPSEC_IPV6_PUBLIC=2804:db8::/32] \
#      [NTPSEC_YES=1] bash scripts/services/ntpsec.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

NTPSEC_IPV4_PUBLIC="${NTPSEC_IPV4_PUBLIC:-}"
NTPSEC_IPV6_PUBLIC="${NTPSEC_IPV6_PUBLIC:-}"
NTPSEC_CONFIG_IPV6="${NTPSEC_CONFIG_IPV6:-ask}"
NTPSEC_CONF="${NTPSEC_CONF:-/etc/ntpsec/ntp.conf}"
NTPSEC_YES="${NTPSEC_YES:-0}"

# Fontes de tempo padrao: servidores NTP.br (IPv4 + IPv6).
# Sobrescreva com NTPSEC_SERVERS="srv1 srv2" se necessario.
NTPSEC_SERVERS="${NTPSEC_SERVERS:-}"
if [ -z "$NTPSEC_SERVERS" ]; then
    NTPSEC_SERVERS="
        2001:12ff:0:7::186 200.160.7.186
        2001:129c:7002:2::147 186.192.158.147
        200.20.186.76
        2001:12ff:0:7::196 200.160.7.196
        2001:12ff::8 200.160.0.8
        2001:12f8:9:1::8 200.189.40.8
        2001:12f8:b:1::8 200.192.232.8
        2001:12ff:0:7::193 200.160.7.193
        2001:12ff:0:7::197 200.160.7.197
        2800:1e0:1080:a::82 200.25.72.82
    "
fi
# Converte quebras de linha em espacos antes de montar o array.
read -r -a SERVIDORES <<< "$(printf '%s' "$NTPSEC_SERVERS" | tr -s '[:space:]' ' ')"

# Redes liberadas por padrao (consulta/sincronizacao, sem modificacao).
REDES_FIXAS=(
    "100.64.0.0/10"
    "192.168.0.0/16"
    "172.16.0.0/12"
    "10.0.0.0/8"
)

# -----------------------------------------------------------------------------
# UI (dialog com fallback texto)
# -----------------------------------------------------------------------------

uso() {
    cat <<EOF
Uso: $(basename "$0") [--help]

Instala o NTPsec e libera o servidor de tempo para as redes:
  ${REDES_FIXAS[*]}
mais os blocos publicos informados.

Variaveis de ambiente:
  NTPSEC_IPV4_PUBLIC  bloco IPv4 publico em CIDR (pedido se ausente; 'nenhum' pula)
  NTPSEC_IPV6_PUBLIC  bloco IPv6 publico em CIDR ('nenhum' pula)
  NTPSEC_CONFIG_IPV6  ask/1/0 — pergunta, configura ou ignora IPv6 (padrao: ask)
  NTPSEC_SERVERS      servidores upstream, separados por espaco
                      (padrao: servidores NTP.br)
  NTPSEC_CONF         arquivo de configuracao (padrao: $NTPSEC_CONF)
  NTPSEC_YES          1 = nao pedir confirmacao
EOF
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --help|-h) uso; exit 0 ;;
            *) warn "Argumento desconhecido: $1" ;;
        esac
        shift
    done
}

tem_dialog() {
    command -v dialog > /dev/null 2>&1
}

# O setup_server.sh executa os modulos dentro de um laco "read ... <<<",
# deixando o stdin em EOF. O terminal do operador continua em /dev/tty.
tem_tty() {
    if [ -c /dev/tty ] && { true < /dev/tty; } 2> /dev/null; then
        return 0
    fi
    [ -t 0 ] && [ -t 1 ]
}

dialog_confirm() {
    local titulo="$1" texto="$2" resposta="" rc=0

    if tem_dialog && tem_tty; then
        dialog --title "$titulo" --yesno "$texto" 14 76 < /dev/tty || rc=$?
        case "$rc" in
            0) return 0 ;;
            1) return 1 ;;
            *) warn "dialog falhou (rc=$rc) — confirmacao recusada"; return 1 ;;
        esac
    fi

    if ! tem_tty; then
        warn "sem terminal interativo — use NTPSEC_YES=1 e informe os blocos no ambiente"
        return 1
    fi

    printf '%s [s/N]: ' "$texto"
    if ! IFS= read -r resposta < /dev/tty; then
        printf '\n'
        return 1
    fi
    case "$resposta" in
        [sSyY]*) return 0 ;;
        *) return 1 ;;
    esac
}

# Retorno: 0 = sim, 1 = nao, 2 = cancelado/sem terminal.
perguntar_sim_nao() {
    local titulo="$1" texto="$2" padrao="$3" rc=0 resposta="" sufixo="[s/N]"

    if tem_dialog && tem_tty; then
        if [ "$padrao" = "1" ]; then
            dialog --title "$titulo" --yesno "$texto" 10 72 < /dev/tty || rc=$?
        else
            dialog --defaultno --title "$titulo" --yesno "$texto" 10 72 < /dev/tty || rc=$?
        fi
        case "$rc" in
            0) return 0 ;;
            1) return 1 ;;
            *) return 2 ;;
        esac
    fi

    if ! tem_tty; then
        return 2
    fi

    [ "$padrao" = "1" ] && sufixo="[S/n]"
    while :; do
        printf '%s %s: ' "$texto" "$sufixo" > /dev/tty
        IFS= read -r resposta < /dev/tty || return 2
        case "${resposta,,}" in
            '') if [ "$padrao" = "1" ]; then return 0; else return 1; fi ;;
            s|sim|y|yes) return 0 ;;
            n|nao|no) return 1 ;;
            *) printf 'Responda s ou n.\n' > /dev/tty ;;
        esac
    done
}

pedir_cidr() {
    local nome="$1" titulo="$2" texto="$3" sugestao="$4" resposta=""
    local aviso="Digite o CIDR, ou 'nenhum' para nao liberar nenhum bloco."

    while :; do
        if tem_dialog && tem_tty; then
            resposta=$(dialog --title "$titulo" --inputbox "$texto\n\n$aviso" 12 76 "$sugestao" \
                3>&1 1>&2 2>&3 < /dev/tty) || return 1
        elif tem_tty; then
            if [ -n "$sugestao" ]; then
                printf '%s [%s]: ' "$texto" "$sugestao" > /dev/tty
            else
                printf '%s: ' "$texto" > /dev/tty
            fi
            IFS= read -r resposta < /dev/tty || return 1
            [ -n "$resposta" ] || resposta="$sugestao"
        else
            die "Defina $nome no ambiente (sem terminal interativo)."
        fi

        [ -n "$resposta" ] && break

        sugestao=""
        printf '\n%s\n' "Resposta vazia. $aviso" > /dev/tty
    done

    printf '%s' "$resposta"
}

# "nenhum"/"none"/"-" significam: nao adicionar regra de ACL para esse bloco.
sem_bloco() {
    case "${1,,}" in
        nenhum|none|'-') return 0 ;;
        *) return 1 ;;
    esac
}

rotulo_bloco() {
    if sem_bloco "$1"; then
        printf 'nenhum'
    else
        printf '%s' "$1"
    fi
}

# -----------------------------------------------------------------------------
# Validacoes e deteccao
# -----------------------------------------------------------------------------

validar_cidr4() {
    local nome="$1" valor="$2" octeto
    if [[ ! "$valor" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/([0-9]|[12][0-9]|3[0-2])$ ]]; then
        die "$nome invalido: '$valor' (use IPv4 em CIDR, ex.: 200.0.0.0/24)"
    fi
    for octeto in "${BASH_REMATCH[@]:1:4}"; do
        [ "$octeto" -le 255 ] || die "$nome invalido: octeto '$octeto' > 255"
    done
}

validar_cidr6() {
    local nome="$1" valor="$2" prefixo
    if [[ "$valor" != *:* ]] || [[ ! "$valor" =~ ^[0-9a-fA-F:]+/([0-9]{1,3})$ ]]; then
        die "$nome invalido: '$valor' (use IPv6 em CIDR, ex.: 2804:db8::/32)"
    fi
    prefixo="${BASH_REMATCH[1]}"
    [ "$prefixo" -le 128 ] || die "$nome invalido: prefixo /$prefixo > 128"
}

detectar_ipv4() {
    local ip=""
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '/src/{print $NF; exit}') || true
    if [ -z "$ip" ]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}') || true
    fi
    if [ -n "$ip" ]; then
        printf '%s/32' "$ip"
    fi
    return 0
}

detectar_ipv6() {
    local ip=""
    ip=$(ip -6 route get 2001:4860:4860::8888 2>/dev/null | awk '/src/{print $NF; exit}') || true
    if [ -n "$ip" ]; then
        printf '%s/128' "$ip"
    fi
    return 0
}

# -----------------------------------------------------------------------------
# Etapas
# -----------------------------------------------------------------------------

apt_com_retry() {
    local desc="$1" rc=0 tentativa=1 max=4 saida=""
    shift

    printf '  %s→%s %-55s' "$BLUE" "$RESET" "$desc"
    while [ "$tentativa" -le "$max" ]; do
        rc=0
        saida=$("$@" 2>&1) || rc=$?
        printf '%s\n' "$saida" >> "$LOG_FILE" 2>/dev/null || true

        if [ "$rc" -eq 0 ]; then
            printf '%sOK%s\n' "$GREEN" "$RESET"
            return 0
        fi

        if printf '%s\n' "$saida" | grep -Eq 'Could not get lock|Unable to acquire the dpkg frontend lock'; then
            printf '\n'
            warn "lock do apt ocupado (tentativa $tentativa/$max) — aguardando 10s"
            sleep 10
            tentativa=$((tentativa + 1))
            printf '  %s→%s %-55s' "$BLUE" "$RESET" "$desc"
            continue
        fi
        break
    done

    printf '%sFALHOU%s\n' "$RED" "$RESET"
    error "Comando falhou (rc=$rc): $*"
    printf '%s\n' "$saida" | tail -n 12 >&2 || true
    return "$rc"
}

instalar_ntpsec() {
    section "NTPsec :: dependencias"
    apt_com_retry "Atualizando listas do APT..." apt-get update -y \
        || die "falha ao atualizar o APT"
    apt_com_retry "Instalando NTPsec..." apt-get install -y ntpsec \
        || die "falha ao instalar o ntpsec"
    ok "ntpsec instalado"
}

configurar_ntpsec() {
    section "NTPsec :: configuracao"
    mkdir -p "$(dirname "$NTPSEC_CONF")"
    # Evita o aviso "statistics directory ... does not exist" do ntpd.
    install -d -o ntpsec -g ntpsec /var/log/ntpsec 2>/dev/null \
        || warn "nao foi possivel criar /var/log/ntpsec (apenas estatisticas)"
    backup_file "$NTPSEC_CONF"

    local tmp="${NTPSEC_CONF}.new" rede servidor
    {
        # Preserva linhas digitadas pelo operador fora dos marcadores.
        if [ -f "$NTPSEC_CONF" ] && grep -q '^# >>> NTPSEC START' "$NTPSEC_CONF"; then
            awk '
                /^# >>> NTPSEC START/ { dentro=1; next }
                /^# <<< NTPSEC END/   { dentro=0; next }
                !dentro { print }
            ' "$NTPSEC_CONF"
        fi

        cat <<EOF
# >>> NTPSEC START
# Servidor NTPsec — UDP/123
driftfile /var/lib/ntpsec/ntp.drift
leapfile /usr/share/zoneinfo/leap-seconds.list
statsdir /var/log/ntpsec/

# Padrao: ignora quem nao estiver listado; "source" libera as respostas
# dos upstreams. Nao usar "noserve" aqui: ele descarta tambem as respostas
# (mode 4) dos proprios servidores de tempo.
restrict default ignore
restrict source kod limited nomodify

# Loopback
restrict 127.0.0.1
restrict ::1

# Upstream NTP.br: libera explicitamente as respostas mesmo com noserve no default.
EOF
        for servidor in "${SERVIDORES[@]}"; do
            printf 'restrict %s\n' "$servidor"
        done

        cat <<EOF

# Redes liberadas (consulta/sincronizacao; sem modificacao)
EOF
        for rede in "${REDES_FIXAS[@]}" "$NTPSEC_IPV4_PUBLIC" "$NTPSEC_IPV6_PUBLIC"; do
            [ -n "$rede" ] || continue
            sem_bloco "$rede" && continue
            printf 'restrict %s kod limited nomodify\n' "$rede"
        done

        cat <<EOF

# Fontes de tempo — NTP.br (sobrescreva com NTPSEC_SERVERS)
EOF
        for servidor in "${SERVIDORES[@]}"; do
            printf 'server %s iburst\n' "$servidor"
        done
        cat <<EOF
# <<< NTPSEC END
EOF
    } > "$tmp"

    mv "$tmp" "$NTPSEC_CONF"
    chmod 644 "$NTPSEC_CONF"
    ok "configuracao escrita em $NTPSEC_CONF (backup em $BACKUP_DIR)"
}

finalizar() {
    section "NTPsec :: finalizacao"
    step "Habilitando ntpsec no boot..." systemctl enable ntpsec > /dev/null 2>&1 \
        || warn "falha ao habilitar no boot"
    if step "Reiniciando ntpsec..." systemctl restart ntpsec; then
        ok "ntpsec ativo ($(systemctl is-active ntpsec 2>/dev/null))"
    else
        warn "ntpsec nao iniciou — veja: journalctl -u ntpsec -n 50"
    fi

    printf '\n'
    info "Servico : ntpsec (UDP/123)"
    info "Config  : $NTPSEC_CONF"
    info "Fontes  : ${SERVIDORES[*]}"
    info "Liberadas:"
    local rede
    for rede in "${REDES_FIXAS[@]}" "$NTPSEC_IPV4_PUBLIC" "$NTPSEC_IPV6_PUBLIC"; do
        [ -n "$rede" ] || continue
        info "  - $(rotulo_bloco "$rede")"
    done
    info "Verificar: ntpq -p"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

main() {
    parse_args "$@"
    check_root
    mkdir -p "$BACKUP_DIR"

    if [ -z "$NTPSEC_IPV4_PUBLIC" ]; then
        NTPSEC_IPV4_PUBLIC=$(pedir_cidr NTPSEC_IPV4_PUBLIC "NTPsec :: IPv4 publico" \
            "Informe o bloco IPv4 publico (CIDR):" "$(detectar_ipv4)") || {
            info "Instalacao cancelada — nada foi alterado."
            exit 0
        }
    fi
    if sem_bloco "$NTPSEC_IPV4_PUBLIC"; then
        NTPSEC_IPV4_PUBLIC=""
    else
        validar_cidr4 "NTPSEC_IPV4_PUBLIC" "$NTPSEC_IPV4_PUBLIC"
    fi

    if [ -z "$NTPSEC_IPV6_PUBLIC" ]; then
        local ipv6_sugerido quer_ipv6=0 padrao=0 rc=0
        ipv6_sugerido=$(detectar_ipv6)
        [ -n "$ipv6_sugerido" ] && padrao=1

        case "${NTPSEC_CONFIG_IPV6,,}" in
            1|s|sim|y|yes)
                quer_ipv6=1
                ;;
            0|n|nao|no|nenhum|'-')
                quer_ipv6=0
                ;;
            ask)
                perguntar_sim_nao "NTPsec :: IPv6 publico" \
                    "Deseja configurar o bloco IPv6 publico?\n\nSe nao, nenhuma regra IPv6 sera adicionada." \
                    "$padrao" && quer_ipv6=1 || rc=$?
                if [ "$rc" -eq 2 ]; then
                    info "Instalacao cancelada — nada foi alterado."
                    exit 0
                fi
                ;;
            *)
                die "NTPSEC_CONFIG_IPV6 invalido: '$NTPSEC_CONFIG_IPV6' (use ask, 1 ou 0)"
                ;;
        esac

        if [ "$quer_ipv6" -eq 1 ]; then
            NTPSEC_IPV6_PUBLIC=$(pedir_cidr NTPSEC_IPV6_PUBLIC "NTPsec :: IPv6 publico" \
                "Informe o bloco IPv6 publico (CIDR):" "$ipv6_sugerido") || {
                info "Instalacao cancelada — nada foi alterado."
                exit 0
            }
        else
            NTPSEC_IPV6_PUBLIC="nenhum"
        fi
    fi
    if sem_bloco "$NTPSEC_IPV6_PUBLIC"; then
        NTPSEC_IPV6_PUBLIC=""
    else
        validar_cidr6 "NTPSEC_IPV6_PUBLIC" "$NTPSEC_IPV6_PUBLIC"
    fi

    section "NTPsec :: parametros"
    info "IPv4 publico : $(rotulo_bloco "$NTPSEC_IPV4_PUBLIC")"
    info "IPv6 publico : $(rotulo_bloco "$NTPSEC_IPV6_PUBLIC")"
    info "Upstream NTP.br: ${#SERVIDORES[@]} servidores"
    info "Redes fixas  : ${REDES_FIXAS[*]}"
    info "Config       : $NTPSEC_CONF"

    if [ "$NTPSEC_YES" != "1" ]; then
        if ! dialog_confirm "NTPsec :: confirmar" \
            "Instalar o NTPsec e liberar estas redes?\n\n${REDES_FIXAS[*]}\n$(rotulo_bloco "$NTPSEC_IPV4_PUBLIC")\n$(rotulo_bloco "$NTPSEC_IPV6_PUBLIC")\n\nUpstream: NTP.br (${#SERVIDORES[@]} servidores)"; then
            info "Instalacao cancelada — nada foi alterado."
            info "Para instalar sem confirmacao: NTPSEC_YES=1 NTPSEC_IPV4_PUBLIC=<cidr|nenhum> NTPSEC_IPV6_PUBLIC=<cidr|nenhum> bash $0"
            exit 0
        fi
    fi

    instalar_ntpsec
    configurar_ntpsec
    finalizar
}

main "$@"

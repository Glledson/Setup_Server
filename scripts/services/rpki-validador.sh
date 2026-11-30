#!/bin/bash
# scripts/services/rpki-validador.sh — RPKI relying party (Routinator) + Route Origin Validation no FRR
# Autor: Gledsom Oliveira
#
# Uso: bash scripts/services/rpki-validador.sh [--help]
# Tambem disponivel no menu SERVICOS > RPKI VALIDADOR do setup_server.sh.
#
# O modulo instala o Routinator (repo NLnet Labs), configura o cache RTR em
# 127.0.0.1:3323 (IPv4 + IPv6) e a API HTTP em 127.0.0.1:8323, e opcionalmente
# injeta no /etc/frr/frr.conf o bloco "rpki" + route-map de ROV entre marcadores.
#
# Variaveis opcionais (ambiente):
#   RPKI_RTR_LISTEN  enderecos RTR separados por virgula (padrao: 127.0.0.1:3323,[::1]:3323)
#   RPKI_HTTP_LISTEN enderecos HTTP separados por virgula (padrao: 127.0.0.1:8323,[::1]:8323)
#   RPKI_BIND_ALL    1 (padrao) = 0.0.0.0:3323/8323 (acessivel pelo IP); 0 = localhost
#   RPKI_LOG_LEVEL   OFF|ERROR|WARN|INFO|DEBUG|TRACE (padrao: INFO)
#   RPKI_REFRESH     intervalo de atualizacao do cache em segundos (padrao: 600)
#   RPKI_FRR_ROV     1|0|ask — habilita ROV no FRR local (padrao: ask)
#   RPKI_CONFIG      caminho da configuracao (padrao: /etc/routinator/routinator.conf)
#   RPKI_CACHE_DIR   cache local do repositorio (padrao: /var/lib/routinator/rpki-cache)
#   RPKI_YES         1 = nao pedir confirmacao (uso em automacao)
#   FRR_CONF, FRR_DAEMONS, BACKUP_DIR (via lib/common.sh)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

RPKI_CONFIG="${RPKI_CONFIG:-/etc/routinator/routinator.conf}"
RPKI_CACHE_DIR="${RPKI_CACHE_DIR:-/var/lib/routinator/rpki-cache}"
RPKI_LISTEN_EXPLICITO=0
if [ -n "${RPKI_RTR_LISTEN:-}" ] || [ -n "${RPKI_HTTP_LISTEN:-}" ] || [ -n "${RPKI_BIND_ALL:-}" ]; then
    RPKI_LISTEN_EXPLICITO=1
fi
# Padrao: acessivel pelo IP da interface (0.0.0.0). Use RPKI_BIND_ALL=0
# para restringir a localhost.
RPKI_BIND_ALL="${RPKI_BIND_ALL:-1}"
if [ "$RPKI_BIND_ALL" = "0" ]; then
    RPKI_RTR_LISTEN="${RPKI_RTR_LISTEN:-127.0.0.1:3323,[::1]:3323}"
    RPKI_HTTP_LISTEN="${RPKI_HTTP_LISTEN:-127.0.0.1:8323,[::1]:8323}"
else
    RPKI_RTR_LISTEN="${RPKI_RTR_LISTEN:-0.0.0.0:3323,[::1]:3323}"
    RPKI_HTTP_LISTEN="${RPKI_HTTP_LISTEN:-0.0.0.0:8323,[::1]:8323}"
fi
RPKI_LOG_LEVEL="${RPKI_LOG_LEVEL:-INFO}"
RPKI_REFRESH="${RPKI_REFRESH:-600}"
RPKI_FRR_ROV="${RPKI_FRR_ROV:-ask}"
RPKI_WAIT_SECONDS="${RPKI_WAIT_SECONDS:-180}"

FRR_CONF="${FRR_CONF:-/etc/frr/frr.conf}"
FRR_DAEMONS="${FRR_DAEMONS:-/etc/frr/daemons}"

MARK_START="# >>> RPKI ROV START"
MARK_END="# <<< RPKI ROV END"

NLNET_KEYRING="/usr/share/keyrings/nlnetlabs-archive-keyring.gpg"
NLNET_LIST="/etc/apt/sources.list.d/nlnetlabs.list"
NLNET_REPO="https://packages.nlnetlabs.nl/linux/debian"

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

uso() {
    cat <<EOF
Uso: $(basename "$0") [--help]

Modulo RPKI VALIDADOR — instala o Routinator (RPKI relying party) e opcionalmente
configura Route Origin Validation (ROV) no FRR local.

Opcoes:
  --help|-h   Exibe esta ajuda

Variaveis de ambiente:
  RPKI_RTR_LISTEN=$RPKI_RTR_LISTEN
  RPKI_HTTP_LISTEN=$RPKI_HTTP_LISTEN
  RPKI_LOG_LEVEL=$RPKI_LOG_LEVEL
  RPKI_REFRESH=$RPKI_REFRESH
  RPKI_FRR_ROV=$RPKI_FRR_ROV   (1|0|ask)
  RPKI_BIND_ALL=$RPKI_BIND_ALL   (1 = 0.0.0.0, 0 = localhost)
  RPKI_CONFIG=$RPKI_CONFIG
  RPKI_CACHE_DIR=$RPKI_CACHE_DIR
  RPKI_YES=${RPKI_YES:-0}   (1 = nao pedir confirmacao)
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

# Ha terminal interativo? O setup_server.sh executa os servicos dentro de um
# laco "while read ... done <<<", entao o stdin herdado fica em EOF — checar
# apenas [ -t 0 ] faria o modulo achar que nao existe terminal e cancelar.
# O terminal do operador continua acessivel em /dev/tty.
tem_tty() {
    if [ -c /dev/tty ] && { true < /dev/tty; } 2> /dev/null; then
        return 0
    fi
    [ -t 0 ] && [ -t 1 ]
}

dialog_msg() {
    local titulo="$1" texto="$2"
    if tem_dialog && tem_tty; then
        dialog --title "$titulo" --msgbox "$texto" 14 74 < /dev/tty || true
    else
        printf '%s\n' "$texto"
    fi
}

dialog_confirm() {
    # $1 titulo, $2 texto, $3 padrao (sim|nao)
    local titulo="$1" texto="$2" padrao="${3:-sim}" resposta="" rc=0

    if tem_dialog && tem_tty; then
        if [ "$padrao" = "nao" ]; then
            dialog --title "$titulo" --yesno "$texto" 14 74 --defaultno < /dev/tty || rc=$?
        else
            dialog --title "$titulo" --yesno "$texto" 14 74 < /dev/tty || rc=$?
        fi
        case "$rc" in
            0) return 0 ;;
            1) return 1 ;;
            *) warn "dialog falhou (rc=$rc) — confirmacao recusada"; return 1 ;;
        esac
    fi

    if ! tem_tty; then
        warn "sem terminal interativo — use RPKI_YES=1 para confirmar automaticamente"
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

# Converte "a:1,b:2" em ["a:1", "b:2"] (TOML)
toml_array() {
    local entrada="$1" saida="" item
    local itens
    itens=$(printf '%s' "$entrada" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' || true)

    while IFS= read -r item; do
        [ -z "$item" ] && continue
        if [ -z "$saida" ]; then
            saida="\"$item\""
        else
            saida="$saida, \"$item\""
        fi
    done <<< "$itens"

    [ -z "$saida" ] && saida="\"127.0.0.1:3323\""
    printf '[%s]' "$saida"
}

# Extrai host e porta do primeiro endereco RTR (aceita [::1]:3323)
primeiro_host_port() {
    local lista="$1" primeiro host porta
    primeiro="${lista%%,*}"
    host="${primeiro%:*}"
    porta="${primeiro##*:}"
    host="${host#[}"
    host="${host%]}"
    printf '%s %s' "$host" "$porta"
}

# IP da interface usada como saida padrao (fallback: hostname -I).
ip_da_interface() {
    local ip
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null \
        | awk '{ for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }')
    [ -n "$ip" ] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    printf '%s' "$ip"
}

# Lista, um por linha, os binds que nao sao loopback.
binds_expostos() {
    local lista="$1" item host
    while IFS= read -r item; do
        [ -z "$item" ] && continue
        host="${item%:*}"
        host="${host#[}"
        host="${host%]}"
        case "$host" in
            127.*|::1) continue ;;
            *) printf '%s\n' "$item" ;;
        esac
    done <<< "$(printf '%s' "$lista" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
}

avisar_exposicao() {
    local expostos item
    expostos=$({ binds_expostos "$RPKI_RTR_LISTEN"; binds_expostos "$RPKI_HTTP_LISTEN"; } | sort -u)

    [ -n "$expostos" ] || return 0

    warn "Routinator escutando fora do loopback:"
    while IFS= read -r item; do
        [ -n "$item" ] && printf '    %s%s%s\n' "$CYAN" "$item" "$RESET"
    done <<< "$expostos"
    warn "RTR/HTTP nao usam autenticacao — libere no firewall somente o necessario"
}

# -----------------------------------------------------------------------------
# Etapas
# -----------------------------------------------------------------------------

instalar_dependencias() {
    section "RPKI VALIDADOR :: dependencias"
    local pacote
    for pacote in dialog curl gnupg rsync ca-certificates lsb-release; do
        if dpkg -s "$pacote" > /dev/null 2>&1; then
            printf '  %-20s %sJA INSTALADO%s\n' "$pacote" "$GREEN" "$RESET"
        else
            step "Instalando $pacote..." apt-get install -y "$pacote"
        fi
    done
}

configurar_repo_nlnet() {
    section "RPKI VALIDADOR :: repositorio NLnet Labs"

    local codename arch
    codename=$(. /etc/os-release 2>/dev/null && printf '%s' "${VERSION_CODENAME:-trixie}")
    [ -n "$codename" ] || codename="trixie"
    arch=$(dpkg --print-architecture 2>/dev/null || printf 'amd64')

    step "Importando chave do repositorio..." \
        bash -c "curl -fsSL https://packages.nlnetlabs.nl/aptkey.asc \
            | gpg --dearmor --yes -o '$NLNET_KEYRING'"
    chmod 0644 "$NLNET_KEYRING"

    # Escreve a linha "deb" com parametros posicionais: dentro de bash -c o
    # conteudo entre apostrofos nao expande, entao $(...) viraria literal.
    # shellcheck disable=SC2016 # "$1".."$5" sao expandidos pelo bash -c interno
    step "Registrando repositorio ($codename/$arch)..." \
        bash -c 'printf "deb [arch=%s signed-by=%s] %s %s main\n" "$1" "$2" "$3" "$4" > "$5"' _ \
        "$arch" "$NLNET_KEYRING" "$NLNET_REPO" "$codename" "$NLNET_LIST"

    if ! grep -Eq '^deb \[arch=[^]]+ signed-by=[^]]+\] https?://' "$NLNET_LIST" 2>/dev/null; then
        die "falha ao escrever $NLNET_LIST (conteudo invalido)"
    fi

    if [ "$arch" != "amd64" ]; then
        warn "a NLnet Labs publica pacotes para $codename somente em amd64 (detectado: $arch)"
    fi

    step "Atualizando listas do APT..." apt-get update
}

instalar_routinator() {
    section "RPKI VALIDADOR :: pacote Routinator"

    if dpkg -s routinator > /dev/null 2>&1; then
        ok "routinator ja instalado ($(routinator --version 2>/dev/null | head -n1))"
    else
        step "Instalando routinator..." apt-get install -y routinator
    fi

    mkdir -p "$RPKI_CACHE_DIR"
    chown -R routinator:routinator "$(dirname "$RPKI_CACHE_DIR")" 2>/dev/null || true
    chmod 0755 "$RPKI_CACHE_DIR"
}

escrever_config() {
    section "RPKI VALIDADOR :: configuracao"

    mkdir -p "$(dirname "$RPKI_CONFIG")"
    backup_file "$RPKI_CONFIG"

    local rtr http
    rtr=$(toml_array "$RPKI_RTR_LISTEN")
    http=$(toml_array "$RPKI_HTTP_LISTEN")

    cat > "$RPKI_CONFIG" <<EOF
# /etc/routinator/routinator.conf
# Gerado por scripts/services/rpki-validador.sh em $(date '+%Y-%m-%d %H:%M:%S')
#
# RPKI relying party (Routinator).
#   RTR  : $RPKI_RTR_LISTEN  (consumido por bgpd/FRR)
#   HTTP : $RPKI_HTTP_LISTEN  (status e validacoes)
#   Cache: $RPKI_CACHE_DIR
#
# Para expor em outra interface, ajuste rtr-listen/http-listen e restrinja
# o acesso por firewall. RPKI_BIND_ALL=1 usa 0.0.0.0 (IPv4) por padrao.

repository-dir = "$RPKI_CACHE_DIR"
rtr-listen = $rtr
http-listen = $http
rtr-tcp-keepalive = 60
log-level = "$RPKI_LOG_LEVEL"
refresh = $RPKI_REFRESH
stale = "reject"
unsafe-vrps = "accept"
unknown-objects = "warn"
EOF

    chmod 0644 "$RPKI_CONFIG"
    ok "configuracao escrita em $RPKI_CONFIG"
    avisar_exposicao
}

habilitar_servico() {
    section "RPKI VALIDADOR :: servico"

    step "Habilitando no boot..." systemctl enable routinator \
        || warn "falha ao habilitar o Routinator no boot"
    step "Reiniciando..." systemctl restart routinator \
        || warn "falha ao reiniciar o Routinator — veja os logs"
    sleep 2

    if systemctl is-active --quiet routinator; then
        ok "routinator ativo"
    else
        warn "routinator nao esta ativo — veja: journalctl -u routinator -n 50 --no-pager"
    fi
}

aguardar_validacao() {
    section "RPKI VALIDADOR :: validacao inicial"

    local http_host http_port espera=0 vrps=0
    http_host=$(primeiro_host_port "$RPKI_HTTP_LISTEN" | cut -d' ' -f1)
    http_port=$(primeiro_host_port "$RPKI_HTTP_LISTEN" | cut -d' ' -f2)
    http_host="${http_host#[}"
    http_host="${http_host%]}"
    [ -n "$http_host" ] || http_host="127.0.0.1"

    info "A primeira validacao completa pode levar alguns minutos (rsync/RRDP + TALs)."

    while [ "$espera" -lt "$RPKI_WAIT_SECONDS" ]; do
        vrps=$(curl -fsS --max-time 5 "http://$http_host:$http_port/metrics" 2>/dev/null \
            | awk '/^routinator_ta_valid_vrps_total/ {s += $2} END {print s + 0}' || echo 0)
        if [ "${vrps:-0}" -gt 0 ] 2> /dev/null; then
            ok "validacao concluida — $vrps VRPs validos"
            return 0
        fi
        sleep 10
        espera=$(( espera + 10 ))
        printf '.'
    done

    printf '\n'
    warn "Cache ainda sem VRPs validos (aguarde a coleta ou veja: systemctl status routinator)"
    warn "Consulte: curl -s http://$http_host:$http_port/status"
    return 0
}

configurar_frr_rov() {
    section "RPKI VALIDADOR :: ROV no FRR"

    if [ ! -f "$FRR_CONF" ] || ! command -v vtysh > /dev/null 2>&1; then
        warn "FRR nao encontrado neste servidor — ROV nao configurada."
        warn "Ressalva: configure o RTR (porta 3323) no roteador de borda para validar as rotas."
        return 0
    fi

    if [ "$RPKI_FRR_ROV" = "0" ]; then
        info "RPKI_FRR_ROV=0 — ROV no FRR ignorada."
        return 0
    fi

    if [ "$RPKI_FRR_ROV" = "ask" ]; then
        if ! dialog_confirm "RPKI VALIDADOR :: ROV no FRR" \
            "Configurar Route Origin Validation no FRR local?\n\n serao inseridos o bloco 'rpki' (cache RTR) e o route-map RPKI-ROV-IN no $FRR_CONF.\nA aplicacao do route-map nos vizinhos permanece manual." "sim"; then
            info "ROV no FRR cancelada — Routinator instalado normalmente."
            return 0
        fi
    fi

    mkdir -p "$BACKUP_DIR"
    backup_file "$FRR_CONF"
    backup_file "$FRR_DAEMONS"

    step "Instalando modulo RPKI do FRR..." \
        bash -c "apt-get install -y frr-rpki-rtrlib > /dev/null 2>&1 || true"

    if [ -f "$FRR_DAEMONS" ]; then
        if grep -q -- '-M rpki' "$FRR_DAEMONS"; then
            info "bgpd_options ja carrega o modulo rpki"
        elif grep -q '^bgpd_options=' "$FRR_DAEMONS"; then
            sed -i -E 's|^(bgpd_options=")(.*)(")$|\1\2 -M rpki\3|' "$FRR_DAEMONS"
            ok "modulo rpki habilitado em bgpd_options"
        else
            warn "bgpd_options nao encontrado em $FRR_DAEMONS"
        fi

        if grep -q '^bgpd=no' "$FRR_DAEMONS" 2>/dev/null; then
            warn "bgpd esta desabilitado em $FRR_DAEMONS — habilite-o para usar a ROV."
        fi
    fi

    local rtr_host rtr_port
    read -r rtr_host rtr_port <<< "$(primeiro_host_port "$RPKI_RTR_LISTEN")"

    local bloco
    bloco=$(mktemp)
    cat > "$bloco" <<EOF
$MARK_START (gerado por rpki-validador.sh em $(date '+%Y-%m-%d %H:%M:%S'))
! Cache RPKI local (Routinator)
rpki
 rpki cache tcp $rtr_host $rtr_port preference 1
exit
!
! Política de ROV: descarta INVÁLIDAS, prefere VÁLIDAS, aceita NOT FOUND
route-map RPKI-ROV-IN deny 10
 match rpki invalid
exit
!
route-map RPKI-ROV-IN permit 20
 match rpki valid
 set local-preference 200
exit
!
route-map RPKI-ROV-IN permit 30
 match rpki notfound
exit
$MARK_END
EOF

    local tmp_conf
    tmp_conf=$(mktemp)
    awk -v ini="$MARK_START" -v fim="$MARK_END" -v blk="$bloco" '
        index($0, ini) == 1 { dentro = 1; next }
        index($0, fim) == 1 { dentro = 0; next }
        dentro { next }
        { linhas[++n] = $0 }
        END {
            ultimo = 0
            for (i = 1; i <= n; i++) if (linhas[i] == "end") ultimo = i
            if (ultimo == 0) {
                for (i = 1; i <= n; i++) print linhas[i]
            } else {
                for (i = 1; i < ultimo; i++) print linhas[i]
            }
            while ((getline linha < blk) > 0) print linha
            close(blk)
            if (ultimo != 0) for (i = ultimo; i <= n; i++) print linhas[i]
        }
    ' "$FRR_CONF" > "$tmp_conf"

    if vtysh -C -f "$tmp_conf" > /dev/null 2>&1; then
        cat "$tmp_conf" > "$FRR_CONF"
        ok "bloco RPKI/ROV inserido entre os marcadores em $FRR_CONF"
    else
        warn "vtysh -C reprovou o bloco RPKI/ROV — $FRR_CONF nao foi alterado"
    fi

    rm -f "$bloco" "$tmp_conf"

    step "Recarregando o FRR..." systemctl reload frr 2> /dev/null || systemctl restart frr

    local vizinhos
    vizinhos=$(grep -E '^[[:space:]]*neighbor [0-9A-Fa-f.:]+ remote-as' "$FRR_CONF" 2>/dev/null \
        | awk '{print $2}' | sort -u | tr '\n' ' ')
    if [ -n "$vizinhos" ]; then
        info "Vizinhos BGP detectados: $vizinhos"
        info "Para aplicar a ROV, use: vtysh -c 'configure terminal' -c 'router bgp <AS>' \\"
        info "  -c 'neighbor <IP> route-map RPKI-ROV-IN in'"
    fi
}

resumo() {
    section "RPKI VALIDADOR :: resumo"

    local rtr_host rtr_port http_host http_port
    read -r rtr_host rtr_port <<< "$(primeiro_host_port "$RPKI_RTR_LISTEN")"
    read -r http_host http_port <<< "$(primeiro_host_port "$RPKI_HTTP_LISTEN")"
    case "$http_host" in
        0.0.0.0|::) http_host=$(ip_da_interface) ;;
    esac
    http_host="${http_host:-127.0.0.1}"

    info "Servico     : routinator ($(systemctl is-active routinator 2>/dev/null || echo inativo))"
    info "Config      : $RPKI_CONFIG"
    info "Cache       : $RPKI_CACHE_DIR"
    info "RTR         : $RPKI_RTR_LISTEN"
    info "HTTP        : $RPKI_HTTP_LISTEN"
    if [ -n "$({ binds_expostos "$RPKI_RTR_LISTEN"; binds_expostos "$RPKI_HTTP_LISTEN"; })" ]; then
        info "Acesso      : rede (0.0.0.0) — http://$http_host:$http_port/"
    else
        info "Acesso      : somente localhost (RPKI_BIND_ALL=0)"
    fi
    info "Log         : journalctl -u routinator -f"
    info "Status      : curl -s http://$http_host:$http_port/status"
    info "Validade    : curl -s 'http://$http_host:$http_port/validity?asn=267456&prefix=181.191.243.0/24'"
    info "Saida usada : 443/tcp (HTTPS/RRDP) e 873/tcp (rsync)"

    dialog_msg "RPKI VALIDADOR :: concluido" \
"Routinator instalado e ativo.\n\nRTR: $RPKI_RTR_LISTEN\nHTTP: $RPKI_HTTP_LISTEN\nStatus: http://$http_host:$http_port/status\nConfig: $RPKI_CONFIG\n\nValide a origem das rotas com o FRR (bloco RPKI/ROV) ou no roteador de borda."
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

main() {
    parse_args "$@"
    check_root
    mkdir -p "$BACKUP_DIR"

    if [ "$RPKI_LISTEN_EXPLICITO" -eq 0 ] && [ "${RPKI_YES:-0}" != "1" ] \
        && dialog_confirm "RPKI VALIDADOR :: acesso" \
            "Restringir o Routinator ao localhost (127.0.0.1)?\n\nNao = escuta em 0.0.0.0 e fica acessivel pelo IP do servidor.\nSim = somente localhost (mais restrito).\nAs portas continuam sujeitas ao firewall." "nao"; then
        RPKI_RTR_LISTEN="127.0.0.1:3323,[::1]:3323"
        RPKI_HTTP_LISTEN="127.0.0.1:8323,[::1]:8323"
        info "Routinator restrito ao localhost"
    fi

    section "RPKI VALIDADOR :: parametros"
    info "RTR   : $RPKI_RTR_LISTEN"
    info "HTTP  : $RPKI_HTTP_LISTEN"
    info "Cache : $RPKI_CACHE_DIR"
    info "Log   : $RPKI_LOG_LEVEL / refresh ${RPKI_REFRESH}s"

    if [ "${RPKI_YES:-0}" != "1" ]; then
        if ! dialog_confirm "RPKI VALIDADOR :: confirmar" \
            "Instalar o Routinator com estes parametros?\n\nRTR : $RPKI_RTR_LISTEN\nHTTP: $RPKI_HTTP_LISTEN" "sim"; then
            info "Instalacao cancelada — nada foi alterado."
            info "Para instalar sem confirmacao: RPKI_YES=1 bash $0"
            exit 0
        fi
    fi

    instalar_dependencias
    configurar_repo_nlnet
    instalar_routinator
    escrever_config
    habilitar_servico
    aguardar_validacao
    configurar_frr_rov
    resumo
}

main "$@"

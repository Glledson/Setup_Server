#!/bin/bash
# scripts/services/rpki-ca.sh — Krill (Certificate Authority RPKI)
# Autor: Glledson Olliver
#
# Uso: bash scripts/services/rpki-ca.sh [--help]
# Tambem disponivel no menu SERVICOS > RPKI CA do setup_server.sh.
#
# O modulo instala o Krill (repo NLnet Labs), escuta em 0.0.0.0:3000 por padrao
# (KRILL_IP=127.0.0.1 restringe a localhost), usa socket Unix para o krillc,
# cria uma CA com handle e gera os XMLs RFC 8183 (Child Request e Publisher
# Request) em /root/rpki-ca/.
#
# O XML do parent NAO e automatizado: o operador envia o Child Request ao
# NIC.br (ou outro parent) e importa a resposta com 'krillc parents add'.
#
# Variaveis opcionais (ambiente):
#   KRILL_LOG_LEVEL   off|error|warn|info|debug|trace (padrao: warn)
#   KRILL_CACHE_DIR   dados da CA (padrao: /var/lib/krill/data)
#   KRILL_TOKEN       arquivo com o token (padrao: /root/krill_token.txt)
#   KRILL_CRED_FILE   resumo de credenciais (padrao: /root/krill_credenciais.txt)
#   KRILL_CA_DIR      XMLs RFC 8183 (padrao: /root/rpki-ca)
#   KRILL_CA_HANDLE   handle da CA (padrao: perguntar; sugestao: isp-ca)
#   KRILL_IP          endereco(s) de escuta (padrao: 0.0.0.0; use 127.0.0.1 para localhost)
#   KRILL_PORT        porta do Krill (padrao: 3000)
#   KRILL_SERVICE_URI base URI publica (padrao: https://localhost:3000/)
#   KRILL_USER        usuario do sistema (padrao: krill)
#   KRILL_GROUP       grupo do sistema (padrao: krill)
#   KRILL_CONF        caminho da configuracao (padrao: /etc/krill.conf)
#   KRILL_YES         1 = nao pedir confirmacao (uso em automacao)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

KRILL_LOG_LEVEL="${KRILL_LOG_LEVEL:-warn}"
KRILL_CACHE_DIR="${KRILL_CACHE_DIR:-/var/lib/krill/data}"
KRILL_TOKEN="${KRILL_TOKEN:-/root/krill_token.txt}"
KRILL_CRED_FILE="${KRILL_CRED_FILE:-/root/krill_credenciais.txt}"
KRILL_CA_DIR="${KRILL_CA_DIR:-/root/rpki-ca}"
KRILL_CA_HANDLE="${KRILL_CA_HANDLE:-}"
KRILL_LISTEN_EXPLICITO=0
if [ -n "${KRILL_IP:-}" ]; then
    KRILL_LISTEN_EXPLICITO=1
fi
# Padrao: acessivel pelo IP da interface. KRILL_IP=127.0.0.1 restringe.
KRILL_IP="${KRILL_IP:-0.0.0.0}"
KRILL_PORT="${KRILL_PORT:-3000}"
KRILL_SERVICE_URI="${KRILL_SERVICE_URI:-https://localhost:3000/}"
KRILL_USER="${KRILL_USER:-krill}"
KRILL_GROUP="${KRILL_GROUP:-krill}"
KRILL_CONF="${KRILL_CONF:-/etc/krill.conf}"

KRILL_SOCKET="/run/krill/krill.sock"

NLNET_KEYRING="/usr/share/keyrings/nlnetlabs-archive-keyring.gpg"
NLNET_LIST="/etc/apt/sources.list.d/nlnetlabs.list"
NLNET_REPO="https://packages.nlnetlabs.nl/linux/debian"

KRILL_ADMIN_TOKEN=""

# -----------------------------------------------------------------------------
# Helpers
# -----------------------------------------------------------------------------

uso() {
    cat <<EOF
Uso: $(basename "$0") [--help]

Modulo RPKI CA — instala o Krill (CA), cria a CA com handle e gera os XMLs
RFC 8183 (Child Request e Publisher Request). O XML do parent NAO e automatizado.

Opcoes:
  --help|-h   Exibe esta ajuda

Variaveis de ambiente:
  KRILL_LOG_LEVEL=$KRILL_LOG_LEVEL
  KRILL_CACHE_DIR=$KRILL_CACHE_DIR
  KRILL_TOKEN=$KRILL_TOKEN
  KRILL_CRED_FILE=$KRILL_CRED_FILE
  KRILL_CA_DIR=$KRILL_CA_DIR
  KRILL_CA_HANDLE=${KRILL_CA_HANDLE:-<perguntar>}
  KRILL_IP=$KRILL_IP   (padrao 0.0.0.0; 127.0.0.1 = somente localhost)
  KRILL_PORT=$KRILL_PORT
  KRILL_SERVICE_URI=$KRILL_SERVICE_URI
  KRILL_USER=$KRILL_USER
  KRILL_GROUP=$KRILL_GROUP
  KRILL_CONF=$KRILL_CONF
  KRILL_YES=${KRILL_YES:-0}   (1 = nao pedir confirmacao)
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
        dialog --title "$titulo" --msgbox "$texto" 16 76 < /dev/tty || true
    else
        printf '%s\n' "$texto"
    fi
}

dialog_confirm() {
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
        warn "sem terminal interativo — use KRILL_YES=1 para confirmar automaticamente"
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

perguntar_handle() {
    local sugestao="isp-ca" handle=""
    while true; do
        if tem_dialog && tem_tty; then
            handle=$(dialog --title "RPKI CA :: handle da CA" \
                --inputbox "Informe o handle da CA (letras, numeros, '-' e '_'):" \
                10 66 "$sugestao" 3>&1 1>&2 2>&3 < /dev/tty) || return 1
        else
            if ! tem_tty; then
                warn "sem terminal interativo — defina KRILL_CA_HANDLE"
                return 1
            fi
            printf 'Handle da CA [%s]: ' "$sugestao"
            IFS= read -r handle < /dev/tty || return 1
            [ -n "$handle" ] || handle="$sugestao"
        fi

        [ -n "$handle" ] || handle="$sugestao"

        if printf '%s' "$handle" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_-]{1,31}$'; then
            printf '%s' "$handle"
            return 0
        fi

        if tem_dialog && tem_tty; then
            dialog --title "RPKI CA :: handle invalido" \
                --msgbox "Use de 2 a 32 caracteres: letras, numeros, '-' ou '_'.\nO primeiro caractere deve ser letra ou numero." \
                10 66 < /dev/tty
        else
            printf 'Handle invalido: use 2-32 caracteres [A-Za-z0-9_-].\n' >&2
        fi
    done
}

gerar_token() {
    if command -v openssl > /dev/null 2>&1; then
        openssl rand -hex 32
        return 0
    fi

    # Fallback sem openssl: 32 bytes de /dev/urandom em hexadecimal.
    dd if=/dev/urandom bs=32 count=1 2> /dev/null | od -An -tx1 | tr -d ' \n'
}

normalizar_nivel_log() {
    local nivel="${1,,}"
    case "$nivel" in
        off|error|warn|info|debug|trace) printf '%s' "$nivel" ;;
        *) printf 'warn' ;;
    esac
}

# -----------------------------------------------------------------------------
# Etapas
# -----------------------------------------------------------------------------

instalar_dependencias() {
    section "RPKI CA :: dependencias"
    local pacote
    for pacote in dialog curl gnupg rsync ca-certificates lsb-release openssl; do
        if dpkg -s "$pacote" > /dev/null 2>&1; then
            printf '  %-20s %sJA INSTALADO%s\n' "$pacote" "$GREEN" "$RESET"
        else
            step "Instalando $pacote..." apt-get install -y "$pacote"
        fi
    done
}

configurar_repo_nlnet() {
    section "RPKI CA :: repositorio NLnet Labs"

    if dpkg -s krill > /dev/null 2>&1; then
        ok "krill ja instalado ($(krill --version 2>/dev/null | head -n1))"
        return 0
    fi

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

instalar_krill() {
    section "RPKI CA :: pacote Krill"

    if dpkg -s krill > /dev/null 2>&1; then
        ok "krill ja instalado ($(krill --version 2>/dev/null | head -n1))"
    else
        step "Instalando krill..." apt-get install -y krill
    fi

    if ! command -v krillc > /dev/null 2>&1; then
        die "krillc nao encontrado apos a instalacao do pacote krill."
    fi
}

definir_token() {
    section "RPKI CA :: token de administracao"

    local token=""

    # Prioridade: token do /etc/krill.conf atual (gerado pelo postinst) >
    # arquivo KRILL_TOKEN ja existente > novo token.
    if [ -f "$KRILL_CONF" ]; then
        token=$(awk -F'"' '/^[[:space:]]*admin_token[[:space:]]*=/{print $2; exit}' "$KRILL_CONF")
    fi

    if [ -z "$token" ] && [ -f "$KRILL_TOKEN" ]; then
        token=$(awk 'NF {print $1; exit}' "$KRILL_TOKEN")
    fi

    if [ -n "$token" ]; then
        info "reutilizando token existente"
    else
        token=$(gerar_token)
        info "novo token gerado"
    fi

    local umask_antigo
    umask_antigo=$(umask)
    umask 077
    printf '%s\n' "$token" > "$KRILL_TOKEN"
    chmod 600 "$KRILL_TOKEN"
    chown root:root "$KRILL_TOKEN"
    umask "$umask_antigo"

    KRILL_ADMIN_TOKEN="$token"
    ok "token salvo em $KRILL_TOKEN"
}

# -----------------------------------------------------------------------------
# Enderecos de escuta (KRILL_IP aceita lista separada por virgula)
# -----------------------------------------------------------------------------

krill_ips() {
    printf '%s' "$KRILL_IP" \
        | tr ',' '\n' \
        | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
        | grep -v '^$' || true
}

# Monta o valor TOML de "ip": string para um endereco, array para varios.
krill_ip_toml() {
    local item saida="" total=0
    while IFS= read -r item; do
        [ -z "$item" ] && continue
        case "$item" in
            *[!0-9A-Fa-f:.]*)
                error "KRILL_IP invalido: '$item'"
                return 1
                ;;
        esac
        total=$(( total + 1 ))
        if [ -z "$saida" ]; then
            saida="\"$item\""
        else
            saida="$saida, \"$item\""
        fi
    done <<< "$(krill_ips)"

    # Bind duplo-stack em 0.0.0.0 + :: costuma falhar com EADDRINUSE.
    if krill_ips | grep -qxF '0.0.0.0' && krill_ips | grep -qxF '::'; then
        error "KRILL_IP: use '0.0.0.0' (IPv4) ou '::' (IPv6), nao os dois"
        return 1
    fi

    if [ "$total" -eq 0 ]; then
        error "KRILL_IP vazio"
        return 1
    fi

    if [ "$total" -eq 1 ]; then
        printf '%s' "$saida"
    else
        printf '[%s]' "$saida"
    fi
}

# Qualquer bind fora do loopback expoe a UI/API na rede.
krill_exposto() {
    local ip
    while IFS= read -r ip; do
        case "$ip" in
            127.*|::1) continue ;;
            *) return 0 ;;
        esac
    done <<< "$(krill_ips)"
    return 1
}

# IP da interface usada como saida padrao (fallback: hostname -I).
ip_da_interface() {
    local ip
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null \
        | awk '{ for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }')
    [ -n "$ip" ] || ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    printf '%s' "$ip"
}

# URL para o operador: troca 0.0.0.0/:: pelo IP da interface.
krill_url() {
    local ip
    ip=$(krill_ips | head -n1)
    case "$ip" in
        0.0.0.0|::) ip=$(ip_da_interface) ;;
    esac
    printf 'https://%s:%s/' "${ip:-127.0.0.1}" "$KRILL_PORT"
}

configurar_krill() {
    section "RPKI CA :: configuracao do Krill"

    local nivel ip_toml
    nivel=$(normalizar_nivel_log "$KRILL_LOG_LEVEL")
    if ! ip_toml=$(krill_ip_toml); then
        die "KRILL_IP invalido: '$KRILL_IP' (use IPs separados por virgula)"
    fi

    local cache="${KRILL_CACHE_DIR%/}/"
    local service_uri="$KRILL_SERVICE_URI"
    local service_uri_auto=0

    # Acesso pelo IP da interface: se o service_uri ainda for o padrao local,
    # acompanha o endereco publicado (evita UI/links apontando para localhost).
    if krill_exposto && [ "$service_uri" = "https://localhost:$KRILL_PORT/" ]; then
        service_uri=$(krill_url)
        service_uri_auto=1
    fi

    case "$service_uri" in
        */) ;;
        *) service_uri="$service_uri/" ;;
    esac

    mkdir -p "$(dirname "$KRILL_CONF")"
    mkdir -p "$BACKUP_DIR"
    backup_file "$KRILL_CONF"

    cat > "$KRILL_CONF" <<EOF
# /etc/krill.conf — Krill CA (RPKI)
# Gerado por scripts/services/rpki-ca.sh em $(date '+%Y-%m-%d %H:%M:%S')
#
#   API/UI : $(krill_url) ($KRILL_IP:$KRILL_PORT)
#   Socket : $KRILL_SOCKET (krillc)
#   Dados  : $cache
#   Token  : $KRILL_TOKEN
#
# Para operar como child CA: envie $KRILL_CA_DIR/child-request.xml ao parent
# (NIC.br), importe a resposta com 'krillc parents add' e configure o
# repositorio com 'krillc repo configure'.

log_type = "syslog"
log_level = "$nivel"
storage_uri = "$cache"
admin_token = "$KRILL_ADMIN_TOKEN"

ip = $ip_toml
port = $KRILL_PORT

unix_socket = "$KRILL_SOCKET"
unix_users = {root = "admin"}

https_mode = "generate"
service_uri = "$service_uri"
EOF

    mkdir -p "$cache"
    if id -u "$KRILL_USER" > /dev/null 2>&1; then
        chown -R "$KRILL_USER":"$KRILL_GROUP" "$cache"
        chown "$KRILL_USER":"$KRILL_GROUP" "$KRILL_CONF"
    else
        warn "usuario $KRILL_USER ainda nao existe — ajuste de permissoes sera refeito pelo servico"
    fi
    chmod 640 "$KRILL_CONF"

    if krill_exposto; then
        warn "Krill escutando em $KRILL_IP:$KRILL_PORT (acessivel pela rede)"
        warn "UI/API usam certificado autoassinado; restrinja por firewall e mantenha o token em segredo"
        if [ "$service_uri_auto" -eq 1 ]; then
            warn "KRILL_SERVICE_URI ajustada para $service_uri (acesso pelo IP da interface)"
        elif [ "${service_uri#https://localhost}" != "$service_uri" ]; then
            warn "KRILL_SERVICE_URI continua local; use o FQDN publico se este Krill for parent/publication server"
        fi
    else
        ok "Krill escutando apenas em $KRILL_IP:$KRILL_PORT"
    fi

    ok "configuracao escrita em $KRILL_CONF"
}

iniciar_servico() {
    section "RPKI CA :: servico Krill"

    step "Habilitando Krill no boot..." systemctl enable krill \
        || warn "falha ao habilitar o Krill no boot"
    step "Iniciando Krill..." systemctl restart krill \
        || warn "falha ao reiniciar o Krill — veja os logs"

    local espera=0
    while [ "$espera" -lt 30 ]; do
        if systemctl is-active --quiet krill; then
            break
        fi
        sleep 1
        espera=$(( espera + 1 ))
    done

    if systemctl is-active --quiet krill; then
        ok "Krill ativo"
    else
        warn "Krill nao esta ativo — verifique: journalctl -u krill -n 50 --no-pager"
        return 0
    fi

    espera=0
    while [ "$espera" -lt 15 ] && [ ! -S "$KRILL_SOCKET" ]; do
        sleep 1
        espera=$(( espera + 1 ))
    done

    if [ -S "$KRILL_SOCKET" ]; then
        ok "socket Unix disponivel em $KRILL_SOCKET"
    else
        warn "socket Unix nao encontrado — o krillc pode falhar; veja os logs"
    fi
}

criar_ca() {
    section "RPKI CA :: criacao da CA"

    if ! systemctl is-active --quiet krill; then
        warn "Krill inativo — criacao da CA ignorada."
        return 0
    fi

    local handle="$KRILL_CA_HANDLE"
    if [ -z "$handle" ]; then
        if ! handle=$(perguntar_handle); then
            warn "Handle nao informado — criacao da CA ignorada."
            return 0
        fi
    fi
    KRILL_CA_HANDLE="$handle"

    if krillc list 2> /dev/null \
        | awk -v h="$handle" '$1 == h { encontrado = 1 } END { exit encontrado ? 0 : 1 }'; then
        ok "CA '$handle' ja existe"
    elif step "Criando CA '$handle'..." krillc add --ca "$handle"; then
        ok "CA '$handle' criada"
    else
        warn "nao foi possivel criar a CA '$handle' — veja 'krillc list' e os logs do Krill"
        return 0
    fi

    mkdir -p "$KRILL_CA_DIR"
    chmod 700 "$KRILL_CA_DIR"

    local child_req="$KRILL_CA_DIR/child-request.xml"
    local pub_req="$KRILL_CA_DIR/publisher-request.xml"

    if step "Gerando Child Request (RFC 8183)..." \
        bash -c "krillc parents request --ca '$handle' > '$child_req'"; then
        chmod 600 "$child_req"
        ok "Child Request: $child_req"
    else
        warn "falha ao gerar o Child Request"
    fi

    if step "Gerando Publisher Request (RFC 8183)..." \
        bash -c "krillc repo request --ca '$handle' > '$pub_req'"; then
        chmod 600 "$pub_req"
        ok "Publisher Request: $pub_req"
    else
        warn "falha ao gerar o Publisher Request"
    fi
}

gerar_credenciais() {
    section "RPKI CA :: credenciais"

    local umask_antigo
    umask_antigo=$(umask)
    umask 077
    cat > "$KRILL_CRED_FILE" <<EOF
# RPKI CA (Krill) — credenciais e caminhos
# Gerado em $(date '+%Y-%m-%d %H:%M:%S')
# Mantenha este arquivo somente com o root (chmod 600).

URL.............: $(krill_url)
                  (certificado self-signed; escuta em $KRILL_IP:$KRILL_PORT)
Socket Unix.....: $KRILL_SOCKET
Token admin.....: $KRILL_ADMIN_TOKEN
CA handle.......: ${KRILL_CA_HANDLE:-<nao criada>}
Configuracao....: $KRILL_CONF
Dados...........: $KRILL_CACHE_DIR
XMLs RFC 8183...: $KRILL_CA_DIR

Comandos uteis:
  krillc list
  krillc show --ca ${KRILL_CA_HANDLE:-HANDLE}
  krillc roas list --ca ${KRILL_CA_HANDLE:-HANDLE}
  curl -k -H "Authorization: Bearer $KRILL_ADMIN_TOKEN" $(krill_url)api/v1/status

Acesso a UI: $(krill_url) (certificado self-signed)
  - tuneis SSH: ssh -L $KRILL_PORT:localhost:$KRILL_PORT root@<servidor>
  - bind atual: $KRILL_IP:$KRILL_PORT (KRILL_IP=127.0.0.1 restringe a localhost)
EOF
    chmod 600 "$KRILL_CRED_FILE"
    chown root:root "$KRILL_CRED_FILE"
    umask "$umask_antigo"
    ok "credenciais salvas em $KRILL_CRED_FILE"
}

documentar_fluxo_rfc8183() {
    section "RPKI CA :: fluxo RFC 8183"

    mkdir -p "$KRILL_CA_DIR"
    chmod 700 "$KRILL_CA_DIR"

    cat > "$KRILL_CA_DIR/LEIA-ME.md" <<EOF
# RPKI com Krill — fluxo RFC 8183

Esta instalacao roda o Krill em $KRILL_IP:$KRILL_PORT ($(krill_url)), com socket Unix
em $KRILL_SOCKET. A CA local foi criada com o handle \`${KRILL_CA_HANDLE:-<nao criada>}\`.

## 1. Solicitar recursos ao parent (NIC.br)

O NIC.br atua como CA pai (NIR/RIR) para recursos delegados no Brasil.

1. Gere o **Child Request** (XML RFC 8183) da sua CA:

       krillc parents request --ca ${KRILL_CA_HANDLE:-HANDLE}

   O arquivo ja foi salvo em \`$KRILL_CA_DIR/child-request.xml\`.

2. Envie esse XML ao NIC.br pelo canal indicado no portal de RPKI do NIC.br
   (abertura de chamado/portal do provedor), junto com a solicitacao de
   configuracao de CA filha e os recursos (ASN e prefixos) que serao ROAados.
   O NIC.br valida os recursos e devolve:
   - **Parent Response** (XML RFC 8183 do parent);
   - **Publisher Response** (XML RFC 8183 do repositorio/publication server).

3. Salve as respostas no servidor, por exemplo:
   - \`$KRILL_CA_DIR/parent-response.xml\`
   - \`$KRILL_CA_DIR/publisher-response.xml\`

## 2. Importar o parent

    krillc parents add --ca ${KRILL_CA_HANDLE:-HANDLE} \\
        --parent nicbr \\
        --response $KRILL_CA_DIR/parent-response.xml

Verifique:

    krillc parents statuses --ca ${KRILL_CA_HANDLE:-HANDLE}
    krillc parents refresh --ca ${KRILL_CA_HANDLE:-HANDLE}

## 3. Configurar o repositorio de publicacao

    krillc repo configure --ca ${KRILL_CA_HANDLE:-HANDLE} \\
        --response $KRILL_CA_DIR/publisher-response.xml

Verifique:

    krillc repo show --ca ${KRILL_CA_HANDLE:-HANDLE}
    krillc repo status --ca ${KRILL_CA_HANDLE:-HANDLE}

## 4. Criar ROAs

    krillc roas update --ca ${KRILL_CA_HANDLE:-HANDLE} --add '181.191.243.0/24 => 267456'
    krillc roas list --ca ${KRILL_CA_HANDLE:-HANDLE}

## 5. Acompanhar

    krillc list
    krillc issues --ca ${KRILL_CA_HANDLE:-HANDLE}
    krillc parents statuses --ca ${KRILL_CA_HANDLE:-HANDLE}
    journalctl -u krill -f

## Observacoes

- O XML do parent **nao** e automatizado por este script: o envio ao NIC.br e
  a importacao das respostas sao passos operacionais (dependem de validacao
  de recursos pelo parent).
- O token de administracao e o resumo de credenciais estao em
  \`$KRILL_CRED_FILE\` (chmod 600).
- Para expor a UI/API fora do servidor, use proxy reverso com TLS ou tunel SSH;
  para liberar direto no bind use \`KRILL_IP=0.0.0.0\` (com firewall), ou
  \`KRILL_IP=127.0.0.1\` para voltar a localhost. Bind atual: \`$KRILL_IP:$KRILL_PORT\`.
- Se este Krill for parent/publication server para CAs remotas, defina
  \`KRILL_SERVICE_URI\` com o FQDN publico (sempre \`https://\`).
EOF

    chmod 600 "$KRILL_CA_DIR/LEIA-ME.md"
    ok "documentacao criada em $KRILL_CA_DIR/LEIA-ME.md"
}

resumo() {
    section "RPKI CA :: resumo"

    info "Servico   : krill ($(systemctl is-active krill 2>/dev/null || echo inativo))"
    info "Config    : $KRILL_CONF"
    info "Dados     : $KRILL_CACHE_DIR"
    info "Escuta    : $KRILL_IP:$KRILL_PORT"
    info "URL       : $(krill_url)"
    info "Socket    : $KRILL_SOCKET"
    if krill_exposto; then
        info "Acesso    : rede (0.0.0.0) — $(krill_url)"
    else
        info "Acesso    : somente localhost (KRILL_IP=127.0.0.1)"
    fi
    info "CA handle : ${KRILL_CA_HANDLE:-<nao criada>}"
    info "Token     : $KRILL_TOKEN"
    info "Credenciais: $KRILL_CRED_FILE"
    info "RFC 8183  : $KRILL_CA_DIR"

    dialog_msg "RPKI CA :: concluido" \
"Krill instalado e configurado.\n\nCA handle: ${KRILL_CA_HANDLE:-<nao criada>}\nURL: $(krill_url)\nEscuta: $KRILL_IP:$KRILL_PORT\nConfig: $KRILL_CONF\nToken: $KRILL_TOKEN\nCredenciais: $KRILL_CRED_FILE\n\nChild Request: $KRILL_CA_DIR/child-request.xml\nPublisher Request: $KRILL_CA_DIR/publisher-request.xml\n\nFluxo RFC 8183 (NIC.br): $KRILL_CA_DIR/LEIA-ME.md"
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

main() {
    parse_args "$@"
    check_root
    mkdir -p "$BACKUP_DIR"

    if [ "$KRILL_LISTEN_EXPLICITO" -eq 0 ] && [ "${KRILL_YES:-0}" != "1" ] \
        && dialog_confirm "RPKI CA :: acesso" \
            "Restringir a UI/API do Krill ao localhost (127.0.0.1)?\n\nNao = escuta em 0.0.0.0 e fica acessivel pelo IP do servidor (https).\nSim = somente localhost (mais restrito).\nO certificado e autoassinado e a UI/API exigem o token admin." "nao"; then
        KRILL_IP="127.0.0.1"
        info "Krill restrito ao localhost"
    fi

    section "RPKI CA :: parametros"
    info "Config    : $KRILL_CONF"
    info "Dados     : $KRILL_CACHE_DIR"
    info "Escuta    : $KRILL_IP:$KRILL_PORT"
    info "URL       : $(krill_url)"
    if krill_exposto; then
        info "Acesso    : rede (0.0.0.0) — $(krill_url)"
    else
        info "Acesso    : somente localhost (KRILL_IP=127.0.0.1)"
    fi
    info "Token     : $KRILL_TOKEN"
    info "Handle    : ${KRILL_CA_HANDLE:-<perguntar>}"

    if [ "${KRILL_YES:-0}" != "1" ]; then
        if ! dialog_confirm "RPKI CA :: confirmar" \
            "Instalar o Krill (CA) com estes parametros?\n\nConfig: $KRILL_CONF\nDados : $KRILL_CACHE_DIR\nEscuta: $KRILL_IP:$KRILL_PORT\nURL   : $(krill_url)" "sim"; then
            info "Instalacao cancelada — nada foi alterado."
            info "Para instalar sem confirmacao: KRILL_YES=1 bash $0"
            exit 0
        fi
    fi

    instalar_dependencias
    configurar_repo_nlnet
    instalar_krill
    definir_token
    configurar_krill
    iniciar_servico
    criar_ca
    gerar_credenciais
    documentar_fluxo_rfc8183
    resumo
}

main "$@"

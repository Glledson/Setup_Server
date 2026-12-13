#!/bin/bash
# lib/common.sh — Funções compartilhadas do Setup Server
# Autor: Glledson Olliver

# ─────────────────────────────────────────────────────────────
# Cores
# ─────────────────────────────────────────────────────────────

RED='\e[31m'
GREEN='\e[32m'
YELLOW='\e[33m'
BLUE='\e[34m'
CYAN='\e[36m'
BOLD='\e[1m'
RESET='\e[0m'

# ─────────────────────────────────────────────────────────────
# Variáveis de caminho (definidas pelo orquestrador)
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="${SCRIPT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOG_FILE="${LOG_FILE:-/var/log/setup.log}"
APT_LOG="${APT_LOG:-/tmp/setup-apt.log}"
BACKUP_DIR="${BACKUP_DIR:-/root/setup_backup_$(date +%Y%m%d_%H%M%S)}"

# MariaDB: vazio = autenticacao via socket local (padrao Debian).
# Defina DB_ROOT_PASS apenas se o usuario root do banco tiver senha.
DB_ROOT_PASS="${DB_ROOT_PASS:-}"

# ─────────────────────────────────────────────────────────────
# Logging e output
# ─────────────────────────────────────────────────────────────

log() {
    echo "[$(date +'%d/%m/%Y %H:%M:%S')] $1" >> "$LOG_FILE"
}

exibir_resultado() {
    if [ "$1" -eq 0 ]; then
        printf '%sOK%s\n' "$GREEN" "$RESET"
    else
        printf '%sFAIL%s\n' "$RED" "$RESET"
    fi
}

info()  { printf "${CYAN}[INFO]${RESET}  %s\n" "$*"; log "[INFO] $*"; }
ok()    { printf "${GREEN}[OK]${RESET}    %s\n" "$*"; log "[OK] $*"; }
warn()  { printf "${YELLOW}[WARN]${RESET}  %s\n" "$*"; log "[WARN] $*"; }
error() { printf "${RED}[ERROR]${RESET} %s\n" "$*" >&2; log "[ERROR] $*"; }
# Nao usar "head" como nome de funcao: isso sombrearia o comando head(1).
section() { printf '\n%s%s══ %s ══%s\n' "$BOLD" "$CYAN" "$*" "$RESET"; }

step() {
    local desc="$1"; shift
    printf "  ${BLUE}→${RESET} %-55s" "$desc"
    local output rc=0
    output=$("$@" 2>&1) || rc=$?
    echo "$output" >> "$LOG_FILE" 2>/dev/null || true
    if [ $rc -eq 0 ]; then
        printf '%sOK%s\n' "$GREEN" "$RESET"
    else
        printf '%sFALHOU%s\n' "$RED" "$RESET"
        error "Comando falhou (rc=$rc): $*"
    fi
    return $rc
}

die() {
    error "$*"
    error "Log salvo em: $LOG_FILE"
    exit 1
}

# ─────────────────────────────────────────────────────────────
# Validações
# ─────────────────────────────────────────────────────────────

check_root() {
    if [ "$EUID" -ne 0 ]; then
        die "Execute este script como root."
    fi
}

# O orquestrador executa os modulos com o stdin do menu; o terminal do
# operador permanece em /dev/tty. Sem TTY nao e possivel usar dialog.
tem_tty() {
    if [ -c /dev/tty ] && { true < /dev/tty; } 2> /dev/null; then
        return 0
    fi
    [ -t 0 ] && [ -t 1 ]
}

# -----------------------------------------------------------------------------
# MariaDB compartilhado entre servicos (evita conflito de senha root)
# -----------------------------------------------------------------------------

mariadb_root() {
    if [ -n "$DB_ROOT_PASS" ]; then
        MYSQL_PWD="$DB_ROOT_PASS" mariadb --user=root "$@"
    else
        mariadb --user=root "$@"
    fi
}

exigir_mariadb_root() {
    if ! mariadb_root -e 'SELECT 1' > /dev/null 2>&1; then
        die "Nao foi possivel conectar no MariaDB como root. Em Debian, root usa auth por socket; se uma senha foi definida, exporte DB_ROOT_PASS."
    fi
}

validar_credencial() {
    local nome="$1"
    local valor="$2"

    if [ -z "$valor" ]; then
        die "Defina a variavel $nome antes de executar este servico."
    fi

    case "$valor" in
        ZABBIX-SETUP|FTP-SETUP|admin|password|123456)
            if [ "${ALLOW_DEFAULT_PASSWORDS:-0}" != "1" ]; then
                die "Senha padrao detectada em $nome. Use um valor forte (ALLOW_DEFAULT_PASSWORDS=1 apenas em laboratorio)."
            fi
            warn "Usando senha padrao em $nome (ALLOW_DEFAULT_PASSWORDS=1)."
            ;;
    esac
}

# A senha e interpolada em SQL, em arquivos de configuracao e em sed/php.
# Caracteres como aspas, '#', espacos, '$' e barras quebram pelo menos um deles.
validar_senha_config() {
    local nome="$1" valor="$2"
    case "$valor" in
        *[!A-Za-z0-9@._+-]*)
            die "$nome contem caractere nao suportado. Use apenas letras, numeros, @ . _ + -"
            ;;
    esac
}

checar_dependencias() {
    if ! command -v dialog > /dev/null 2>&1; then
        echo "Instalando dialog (necessário para o menu)..."
        apt-get update -y > /dev/null 2>&1
        apt-get install -y dialog > /dev/null 2>&1
        exibir_resultado $?
    fi
}

# ─────────────────────────────────────────────────────────────
# Backup
# ─────────────────────────────────────────────────────────────

init_backup() {
    mkdir -p "$BACKUP_DIR"
    info "Backups em: $BACKUP_DIR"
}

backup_file() {
    local file="$1"
    if [ -f "$file" ]; then
        cp -p "$file" "$BACKUP_DIR/$(basename "$file").bak" 2>/dev/null || true
    fi
}

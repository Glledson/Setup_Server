#!/bin/bash
# scripts/services/ftp.sh — Pure-FTPd + MariaDB com senhas hashadas (SHA-512 crypt)
# Autor: Gledsom Oliveira
# Uso: DB_PASS='senha-forte' [FTP_PASS='senha-forte'] bash scripts/services/ftp.sh
#      Sem DB_PASS, a senha e pedida via dialog (ou texto, sem TTY).
#      FTP_YES=1 dispensa a confirmacao.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

DB_ROOT_PASS="${DB_ROOT_PASS:-}"      # vazio = autenticacao via socket root
DB_NAME="${DB_NAME:-pureftpd}"
DB_USER="${DB_USER:-pureftpd}"
DB_PASS="${DB_PASS:-}"                # obrigatorio (pedido se ausente)
FTP_PASS="${FTP_PASS:-}"              # gerado automaticamente se ausente
FTP_UID_GID="${FTP_UID_GID:-2001}"
FTP_BASE_DIR="${FTP_BASE_DIR:-/var/pure-ftpd}"
SSL_PATH="${SSL_PATH:-/etc/ssl/private}"
CRED_FILE="${CRED_FILE:-/root/ftp_credenciais.txt}"
FTP_YES="${FTP_YES:-0}"

CRED_FILE_GRAVADO=0

# -----------------------------------------------------------------------------
# UI (dialog com fallback texto)
# -----------------------------------------------------------------------------

uso() {
    cat <<EOF
Uso: $(basename "$0") [--help]

Instala Pure-FTPd com autenticacao em MariaDB (senhas SHA-512 crypt).

Variaveis de ambiente:
  DB_PASS       senha do usuario ${DB_USER} no MariaDB (obrigatoria; pedida se ausente)
  FTP_PASS      senha das contas FTP semeadas (gerada se ausente)
  DB_ROOT_PASS  senha root do MariaDB (vazio = socket root)
  FTP_UID_GID   UID/GID do usuario virtual (padrao: 2001)
  FTP_YES       1 = nao pedir confirmacao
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
    local titulo="$1" texto="$2" padrao="${3:-sim}" resposta="" rc=0

    if tem_dialog && tem_tty; then
        if [ "$padrao" = "nao" ]; then
            dialog --title "$titulo" --yesno "$texto" 14 76 --defaultno < /dev/tty || rc=$?
        else
            dialog --title "$titulo" --yesno "$texto" 14 76 < /dev/tty || rc=$?
        fi
        case "$rc" in
            0) return 0 ;;
            1) return 1 ;;
            *) warn "dialog falhou (rc=$rc) — confirmacao recusada"; return 1 ;;
        esac
    fi

    if ! tem_tty; then
        warn "sem terminal interativo — use FTP_YES=1 e DB_PASS no ambiente"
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

pedir_db_pass() {
    local senha=""

    if tem_dialog && tem_tty; then
        senha=$(dialog --title "FTP :: senha do banco" --passwordbox \
            "Informe a senha do usuario ${DB_USER} no MariaDB:" \
            10 66 3>&1 1>&2 2>&3 < /dev/tty) || return 1
    elif tem_tty; then
        printf 'Senha do usuario %s no MariaDB: ' "$DB_USER" > /dev/tty
        IFS= read -r senha < /dev/tty || return 1
    else
        warn "sem terminal interativo para pedir a senha"
        return 1
    fi

    printf '%s' "$senha"
}

# -----------------------------------------------------------------------------
# Validacoes
# -----------------------------------------------------------------------------

# A senha e interpolada em SQL e na linha MYSQLPassword do mysql.conf:
# caracteres como aspas, '#', espacos e barras quebram um dos dois.
validar_senha_config() {
    local nome="$1" valor="$2"
    case "$valor" in
        *[!A-Za-z0-9@._+-]*)
            die "$nome contem caractere nao suportado. Use apenas letras, numeros, @ . _ + -"
            ;;
    esac
}

validar_identificador() {
    local nome="$1" valor="$2"
    case "$valor" in
        ''|[0-9]*|*[!A-Za-z0-9_]*)
            die "$nome invalido: '$valor' (use letras, numeros e _, comecando com letra)"
            ;;
    esac
}

validar_uid_gid() {
    case "$FTP_UID_GID" in
        ''|*[!0-9]*) die "FTP_UID_GID deve ser numerico (recebido: '$FTP_UID_GID')" ;;
    esac
    [ "$FTP_UID_GID" -ge 1000 ] || die "FTP_UID_GID deve ser >= 1000 (recebido: $FTP_UID_GID)"
}

# -----------------------------------------------------------------------------
# APT com retry (o lock do dpkg pode ficar ocupado por triggers do pacote anterior)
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
    error "Se o lock persistir: ps aux | grep -E 'apt|dpkg' ; dpkg --configure -a"
    printf '%s\n' "$saida" | tail -n 12 >&2 || true
    return "$rc"
}

# -----------------------------------------------------------------------------
# Etapas
# -----------------------------------------------------------------------------

instalar_dependencias() {
    section "FTP :: dependencias"
    apt_com_retry "Atualizando listas do APT..." apt-get update -y \
        || die "falha ao atualizar o APT"
    apt_com_retry "Instalando dependencias basicas..." apt-get install -y sudo curl wget gnupg2 openssl \
        || die "falha ao instalar dependencias basicas"
    ok "dependencias basicas instaladas"
}

instalar_pacotes() {
    section "FTP :: pacotes"
    local faltando=() pacote

    for pacote in mariadb-server mariadb-client pure-ftpd-mysql; do
        if dpkg -s "$pacote" > /dev/null 2>&1; then
            printf '  -> %-24s%sJA INSTALADO%s\n' "$pacote" "$GREEN" "$RESET"
        else
            faltando+=("$pacote")
        fi
    done

    if [ "${#faltando[@]}" -gt 0 ]; then
        # Uma unica chamada evita disputa de lock entre os proprios pacotes.
        apt_com_retry "Instalando ${faltando[*]}..." apt-get install -y "${faltando[@]}" \
            || die "falha ao instalar: ${faltando[*]}"
    fi
}

provisionar_mariadb() {
    section "FTP :: MariaDB"
    step "Habilitando MariaDB no boot..." systemctl enable mariadb
    step "Iniciando MariaDB..." systemctl start mariadb
    exigir_mariadb_root
    mariadb_root <<EOF
CREATE DATABASE IF NOT EXISTS ${DB_NAME};
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT SELECT, INSERT, UPDATE, DELETE ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost.localdomain' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost.localdomain' IDENTIFIED BY '${DB_PASS}';
GRANT SELECT, INSERT, UPDATE, DELETE ON ${DB_NAME}.* TO '${DB_USER}'@'localhost.localdomain';
FLUSH PRIVILEGES;
USE ${DB_NAME};
CREATE TABLE IF NOT EXISTS ftpd (
    User varchar(16) NOT NULL default '',
    status enum('0','1') NOT NULL default '0',
    Password varchar(255) NOT NULL default '',
    Uid varchar(11) NOT NULL default '-1',
    Gid varchar(11) NOT NULL default '-1',
    Dir varchar(255) NOT NULL default '',
    ULBandwidth smallint(5) NOT NULL default '0',
    DLBandwidth smallint(5) NOT NULL default '0',
    comment varchar(255) NOT NULL default '',
    ipaccess varchar(64) NOT NULL default '*',
    QuotaSize smallint(5) NOT NULL default '0',
    QuotaFiles int(11) NOT NULL default 0,
    PRIMARY KEY (User)
);
ALTER TABLE ftpd MODIFY Password varchar(255) NOT NULL default '';
EOF
    ok "banco ${DB_NAME} provisionado"
}

configurar_usuario() {
    section "FTP :: usuario de sistema"

    local gid_atual uid_atual
    if getent group ftpgroup > /dev/null 2>&1; then
        gid_atual=$(getent group ftpgroup | cut -d: -f3)
        if [ "$gid_atual" != "$FTP_UID_GID" ]; then
            die "ftpgroup ja existe com GID $gid_atual (esperado $FTP_UID_GID). Ajuste FTP_UID_GID."
        fi
    else
        getent group "$FTP_UID_GID" > /dev/null 2>&1 \
            && die "GID $FTP_UID_GID ja pertence a outro grupo. Ajuste FTP_UID_GID."
        step "Criando grupo ftpgroup ($FTP_UID_GID)..." groupadd -g "$FTP_UID_GID" ftpgroup
    fi

    if id -u ftpuser > /dev/null 2>&1; then
        uid_atual=$(id -u ftpuser)
        gid_atual=$(id -g ftpuser)
        if [ "$uid_atual" != "$FTP_UID_GID" ] || [ "$gid_atual" != "$FTP_UID_GID" ]; then
            die "ftpuser ja existe com UID:GID $uid_atual:$gid_atual (esperado $FTP_UID_GID:$FTP_UID_GID)."
        fi
    else
        getent passwd "$FTP_UID_GID" > /dev/null 2>&1 \
            && die "UID $FTP_UID_GID ja pertence a outro usuario. Ajuste FTP_UID_GID."
        step "Criando usuario ftpuser ($FTP_UID_GID)..." \
            useradd -u "$FTP_UID_GID" -s /bin/false -d /dev/null \
                    -c "pureftpd user" -g ftpgroup ftpuser
    fi

    mkdir -p "$FTP_BASE_DIR"
    local defaults=/etc/default/pure-ftpd-common
    if [ -f "$defaults" ]; then
        backup_file "$defaults"
        sed -i "s/^UPLOADUID=.*/UPLOADUID=$FTP_UID_GID/" "$defaults"
        sed -i "s/^UPLOADGID=.*/UPLOADGID=$FTP_UID_GID/" "$defaults"
    else
        warn "$defaults ausente — UPLOADUID/UPLOADGID nao ajustados"
    fi
    ok "usuario/grupo ftpgroup($FTP_UID_GID) configurado"
}

configurar_pureftpd() {
    section "FTP :: integracao Pure-FTPd + MariaDB"

    local conf=/etc/pure-ftpd/db/mysql.conf
    mkdir -p "$(dirname "$conf")"
    backup_file "$conf"

    # \L = login, \R = IP de origem (substituidos em tempo de execucao).
    cat > "$conf" <<EOF
MYSQLSocket /var/run/mysqld/mysqld.sock
MYSQLUser $DB_USER
MYSQLPassword $DB_PASS
MYSQLDatabase $DB_NAME
MYSQLCrypt crypt
MYSQLGetPW SELECT Password FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MYSQLGetUID SELECT Uid FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MYSQLGetGID SELECT Gid FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MYSQLGetDir SELECT Dir FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MySQLGetBandwidthUL SELECT ULBandwidth FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MySQLGetBandwidthDL SELECT DLBandwidth FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MySQLGetQTASZ SELECT QuotaSize FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
MySQLGetQTAFS SELECT QuotaFiles FROM ftpd WHERE User='\L' AND status='1' AND (ipaccess = '*' OR ipaccess LIKE '\R')
EOF
    chmod 600 "$conf"
    ok "mysql.conf escrito (MYSQLCrypt crypt; backup em $BACKUP_DIR)"
}

configurar_tls() {
    section "FTP :: TLS"
    mkdir -p "$SSL_PATH"

    local dh="$SSL_PATH/pure-ftpd-dhparams.pem"
    local pem="$SSL_PATH/pure-ftpd.pem"

    if [ ! -f "$dh" ]; then
        step "Gerando DH params 2048..." openssl dhparam -out "$dh" 2048
    fi
    if [ ! -f "$pem" ]; then
        step "Gerando certificado autoassinado..." \
            openssl req -x509 -nodes -newkey rsa:2048 -sha256 \
                -keyout "$pem" -out "$pem" -subj "/CN=pure-ftpd"
    fi
    chmod 600 "$dh" "$pem"

    printf 'yes\n' > /etc/pure-ftpd/conf/ChrootEveryone
    printf 'yes\n' > /etc/pure-ftpd/conf/CreateHomeDir
    printf '2\n'   > /etc/pure-ftpd/conf/TLS
    printf 'HIGH\n' > /etc/pure-ftpd/conf/TLSCipherSuite
    ok "chroot ativo e TLS obrigatorio"
}

semear_contas() {
    section "FTP :: contas semeadas"

    local inseridos=0 existentes=0
    local entry user subdir dir existe

    for entry in "ftp-mk:mk" "ftp-sw:sw" "ftp-bgp:bgp" "ftp-olt:olt" "ftp-erp:erp" "ftp-srv:srv"; do
        user="${entry%%:*}"
        subdir="${entry##*:}"
        dir="${FTP_BASE_DIR}/${subdir}"

        mkdir -p "$dir"
        chown "${FTP_UID_GID}:${FTP_UID_GID}" "$dir"

        existe=$(mariadb_root -N -B -e "USE ${DB_NAME}; SELECT COUNT(*) FROM ftpd WHERE User='${user}'") \
            || die "falha ao consultar a conta ${user}"
        case "$existe" in
            ''|*[!0-9]*) die "resposta inesperada do MariaDB para ${user}: '$existe'" ;;
        esac

        if [ "$existe" -eq 0 ]; then
            mariadb_root -e "USE ${DB_NAME}; INSERT INTO ftpd (User, status, Password, Uid, Gid, Dir) VALUES ('${user}', '1', '${FTP_HASH}', '${FTP_UID_GID}', '${FTP_UID_GID}', '${dir}')" \
                || die "falha ao inserir a conta ${user}"
            inseridos=$((inseridos + 1))
        else
            existentes=$((existentes + 1))
        fi
    done

    ok "contas semeadas (novas: $inseridos, ja existiam: $existentes)"

    if [ "$existentes" -gt 0 ]; then
        warn "$existentes conta(s) ja existiam — as senhas NAO foram alteradas"
        info "Para trocar uma senha: gere o hash com 'openssl passwd -6 -salt <salt> <senha>' e faca UPDATE em ${DB_NAME}.ftpd"
    fi

    if [ "$senha_ftp_gerada" -eq 1 ] && [ "$inseridos" -gt 0 ]; then
        local umask_antigo
        umask_antigo=$(umask)
        umask 077
        {
            echo "SETUP — credenciais FTP geradas automaticamente"
            echo "Gerado em: $(date '+%Y-%m-%d %H:%M:%S')"
            echo
            echo "Senha das contas semeadas: $FTP_PASS"
            echo "Hash SHA-512 crypt: $FTP_HASH"
            echo "Senha do usuario do banco (DB_PASS): $DB_PASS"
            echo "Contas: ftp-mk, ftp-sw, ftp-bgp, ftp-olt, ftp-erp, ftp-srv"
        } > "$CRED_FILE"
        chmod 600 "$CRED_FILE"
        umask "$umask_antigo"
        CRED_FILE_GRAVADO=1
        info "Senha gerada salva em $CRED_FILE (chmod 600)"
    elif [ "$senha_ftp_gerada" -eq 1 ]; then
        warn "Nenhuma conta nova: a senha gerada nao foi aplicada e nao sera salva"
    fi
}

finalizar() {
    section "FTP :: finalizacao"
    systemctl enable pure-ftpd-mysql > /dev/null 2>&1 || warn "falha ao habilitar no boot"
    if step "Reiniciando pure-ftpd-mysql..." systemctl restart pure-ftpd-mysql; then
        ok "pure-ftpd-mysql ativo"
    else
        warn "pure-ftpd-mysql nao iniciou — veja: journalctl -u pure-ftpd-mysql -n 50"
    fi

    printf '\n'
    info "Servico : pure-ftpd-mysql"
    info "Banco   : ${DB_NAME} (usuario ${DB_USER})"
    info "Base    : ${FTP_BASE_DIR}"
    info "Contas  : ftp-mk, ftp-sw, ftp-bgp, ftp-olt, ftp-erp, ftp-srv"
    if [ "$CRED_FILE_GRAVADO" -eq 1 ]; then
        info "Credenciais em: $CRED_FILE"
    else
        info "Senha FTP: definida pelo operador (nenhum arquivo de credenciais gravado)"
    fi
}

# -----------------------------------------------------------------------------
# Main
# -----------------------------------------------------------------------------

main() {
    parse_args "$@"
    check_root
    mkdir -p "$BACKUP_DIR"

    if [ -z "$DB_PASS" ]; then
        if ! tem_tty; then
            die "Defina DB_PASS no ambiente (sem terminal interativo)."
        fi
        if ! DB_PASS=$(pedir_db_pass); then
            info "Instalacao cancelada — nada foi alterado."
            exit 0
        fi
        [ -n "$DB_PASS" ] || die "DB_PASS nao pode ser vazio"
    fi

    validar_credencial "DB_PASS" "$DB_PASS"
    validar_senha_config "DB_PASS" "$DB_PASS"
    validar_identificador "DB_NAME" "$DB_NAME"
    validar_identificador "DB_USER" "$DB_USER"
    validar_uid_gid

    section "FTP :: parametros"
    info "Banco   : $DB_NAME (usuario $DB_USER)"
    info "Base    : $FTP_BASE_DIR"
    info "UID/GID : $FTP_UID_GID"
    info "Contas  : ftp-mk, ftp-sw, ftp-bgp, ftp-olt, ftp-erp, ftp-srv"

    if [ "$FTP_YES" != "1" ]; then
        if ! dialog_confirm "FTP :: confirmar" \
            "Instalar o Pure-FTPd com MariaDB e estes parametros?\n\nBanco: $DB_NAME ($DB_USER)\nBase: $FTP_BASE_DIR\nUID/GID: $FTP_UID_GID\n\nA senha do banco sera gravada em /etc/pure-ftpd/db/mysql.conf (chmod 600)." "sim"; then
            info "Instalacao cancelada — nada foi alterado."
            info "Para instalar sem confirmacao: FTP_YES=1 DB_PASS='...' bash $0"
            exit 0
        fi
    fi

    senha_ftp_gerada=0
    if [ -z "$FTP_PASS" ]; then
        FTP_PASS="$(openssl rand -hex 18)"
        senha_ftp_gerada=1
    fi
    validar_credencial "FTP_PASS" "$FTP_PASS"
    FTP_HASH="$(openssl passwd -6 -salt "$(openssl rand -hex 8)" "$FTP_PASS")"

    instalar_dependencias
    instalar_pacotes
    provisionar_mariadb
    configurar_usuario
    configurar_pureftpd
    configurar_tls
    semear_contas
    finalizar
}

main "$@"

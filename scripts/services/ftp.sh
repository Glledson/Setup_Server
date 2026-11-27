#!/bin/bash
# scripts/services/ftp.sh — Pure-FTPd + MariaDB com senhas hashadas (SHA-512 crypt)
# Autor: Gledsom Oliveira
# Uso: DB_PASS='senha-forte' [FTP_PASS='senha-forte'] bash scripts/services/ftp.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../../lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

DB_ROOT_PASS="${DB_ROOT_PASS:-}"      # vazio = autenticacao via socket root
DB_NAME="${DB_NAME:-pureftpd}"
DB_USER="${DB_USER:-pureftpd}"
DB_PASS="${DB_PASS:-}"                # obrigatorio
FTP_PASS="${FTP_PASS:-}"              # gerado automaticamente se ausente
FTP_UID_GID="${FTP_UID_GID:-2001}"
FTP_BASE_DIR="${FTP_BASE_DIR:-/var/pure-ftpd}"
SSL_PATH="${SSL_PATH:-/etc/ssl/private}"
CRED_FILE="${CRED_FILE:-/root/ftp_credenciais.txt}"

section "FTP :: dependencias"
apt-get update -y > /dev/null 2>&1
apt-get install -y sudo curl wget gnupg2 openssl > /dev/null 2>&1
ok "dependencias basicas instaladas"

section "FTP :: credenciais"
validar_credencial "DB_PASS" "$DB_PASS"
senha_ftp_gerada=0
if [ -z "$FTP_PASS" ]; then
    FTP_PASS="$(openssl rand -hex 18)"
    senha_ftp_gerada=1
fi
validar_credencial "FTP_PASS" "$FTP_PASS"
FTP_HASH="$(openssl passwd -6 -salt "$(openssl rand -hex 8)" "$FTP_PASS")"

section "FTP :: pacotes"
for pacote in mariadb-server mariadb-client pure-ftpd-mysql; do
    printf '  -> %-24s' "$pacote"
    if dpkg -s "$pacote" > /dev/null 2>&1; then
        printf '%sJA INSTALADO%s\n' "$GREEN" "$RESET"
    else
        apt-get install -y "$pacote" > /dev/null 2>&1
        ok "instalado"
    fi
done

section "FTP :: MariaDB"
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

section "FTP :: usuario de sistema"
groupadd -g "$FTP_UID_GID" ftpgroup 2>/dev/null || true
if ! id -u ftpuser > /dev/null 2>&1; then
    useradd -u "$FTP_UID_GID" -s /bin/false -d /dev/null -c "pureftpd user" -g ftpgroup ftpuser
fi
mkdir -p "$FTP_BASE_DIR"
sed -i "s/^UPLOADUID=.*/UPLOADUID=$FTP_UID_GID/" /etc/default/pure-ftpd-common
sed -i "s/^UPLOADGID=.*/UPLOADGID=$FTP_UID_GID/" /etc/default/pure-ftpd-common
ok "usuario/grupo ftpgroup($FTP_UID_GID) configurado"

section "FTP :: integracao Pure-FTPd + MariaDB"
[ ! -f /etc/pure-ftpd/db/mysql.conf ] || mv /etc/pure-ftpd/db/mysql.conf /etc/pure-ftpd/db/mysql.conf_orig
cat <<EOF > /etc/pure-ftpd/db/mysql.conf
MYSQLSocket /var/run/mysqld/mysqld.sock
MYSQLUser $DB_USER
MYSQLPassword $DB_PASS
MYSQLDatabase $DB_NAME
MYSQLCrypt crypt
MYSQLGetPW SELECT Password FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MYSQLGetUID SELECT Uid FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MYSQLGetGID SELECT Gid FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MYSQLGetDir SELECT Dir FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MySQLGetBandwidthUL SELECT ULBandwidth FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MySQLGetBandwidthDL SELECT DLBandwidth FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MySQLGetQTASZ SELECT QuotaSize FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
MySQLGetQTAFS SELECT QuotaFiles FROM ftpd WHERE User="\L" AND status="1" AND (ipaccess = "*" OR ipaccess LIKE "\R")
EOF
chmod 600 /etc/pure-ftpd/db/mysql.conf
ok "mysql.conf escrito (MYSQLCrypt crypt)"

section "FTP :: TLS"
mkdir -p "$SSL_PATH"
[ -f /etc/ssl/private/pure-ftpd-dhparams.pem ] \
    || openssl dhparam -out /etc/ssl/private/pure-ftpd-dhparams.pem 2048 > /dev/null 2>&1
[ -f "$SSL_PATH/pure-ftpd.pem" ] \
    || openssl req -x509 -nodes -newkey rsa:2048 -sha256 \
        -keyout "$SSL_PATH/pure-ftpd.pem" \
        -out "$SSL_PATH/pure-ftpd.pem" \
        -subj "/CN=pure-ftpd" > /dev/null 2>&1
chmod 600 "$SSL_PATH"/*.pem
ok "certificados TLS prontos"

section "FTP :: politicas de seguranca"
echo "yes" > /etc/pure-ftpd/conf/ChrootEveryone
echo "yes" > /etc/pure-ftpd/conf/CreateHomeDir
echo "2" > /etc/pure-ftpd/conf/TLS
echo "HIGH" > /etc/pure-ftpd/conf/TLSCipherSuite
ok "chroot ativo e TLS obrigatorio"

section "FTP :: contas semeadas"
inseridos=0
for entry in "ftp-mk:mk" "ftp-sw:sw" "ftp-bgp:bgp" "ftp-olt:olt" "ftp-erp:erp" "ftp-srv:srv"; do
    user="${entry%%:*}"
    subdir="${entry##*:}"
    dir="${FTP_BASE_DIR}/${subdir}"
    mkdir -p "$dir"
    chown "${FTP_UID_GID}:${FTP_UID_GID}" "$dir"
    existe=$(mariadb_root -N -B -e "USE ${DB_NAME}; SELECT COUNT(*) FROM ftpd WHERE User='${user}'")
    if [ "$existe" -eq 0 ]; then
        mariadb_root -e "USE ${DB_NAME}; INSERT INTO ftpd (User, status, Password, Uid, Gid, Dir) VALUES ('${user}', '1', '${FTP_HASH}', '${FTP_UID_GID}', '${FTP_UID_GID}', '${dir}')"
        inseridos=$((inseridos + 1))
    fi
done
ok "contas semeadas (novas: $inseridos)"

if [ "$senha_ftp_gerada" -eq 1 ] && [ "$inseridos" -gt 0 ]; then
    {
        echo "SETUP — credenciais FTP geradas automaticamente"
        echo "Gerado em: $(date '+%Y-%m-%d %H:%M:%S')"
        echo
        echo "Senha das contas semeadas: $FTP_PASS"
        echo "Hash SHA-512 crypt: $FTP_HASH"
        echo "Senha do usuario do banco (DB_PASS): $DB_PASS"
    } > "$CRED_FILE"
    chmod 600 "$CRED_FILE"
    info "Senha gerada salva em $CRED_FILE (chmod 600)"
elif [ "$senha_ftp_gerada" -eq 1 ]; then
    warn "Contas ja existiam; a senha gerada nao foi aplicada. Mantenha a senha cadastrada ou redefina manualmente."
fi

section "FTP :: finalizacao"
systemctl enable pure-ftpd-mysql > /dev/null 2>&1
systemctl restart pure-ftpd-mysql
ok "pure-ftpd-mysql ativo ($(systemctl is-active pure-ftpd-mysql 2>/dev/null))"

printf '\n'
info "Servico : pure-ftpd-mysql"
info "Banco   : ${DB_NAME} (usuario ${DB_USER})"
info "Base    : ${FTP_BASE_DIR}"
info "Contas  : ftp-mk, ftp-sw, ftp-bgp, ftp-olt, ftp-erp, ftp-srv"
info "Credenciais em: $CRED_FILE"

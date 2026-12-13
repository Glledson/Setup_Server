#!/bin/bash
# scripts/services/monitoring.sh — Instalação e configuração Zabbix + Grafana
# Autor: Gledsom Oliveira
# Versão: 1.2 (paths corrigidos, senhas configuráveis)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

check_root

DB_PASS="${DB_PASS:-}"
GRAFANA_VERSION="${GRAFANA_VERSION:-12.0.0}"

validar_credencial "DB_PASS" "$DB_PASS"
validar_senha_config "DB_PASS" "$DB_PASS"

# ─────────────────────────────────────────────────────────────
# 1. Validação e dependências
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Validação inicial...${RESET}"
apt-get update -y > /dev/null 2>&1
apt-get install -y sudo curl wget gnupg2 musl libfontconfig1 adduser > /dev/null 2>&1
echo -e "${GREEN}OK${RESET}"

# ─────────────────────────────────────────────────────────────
# 2. Repositórios Zabbix e Grafana
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Configurando repositórios...${RESET}"

wget -q https://repo.zabbix.com/zabbix/7.4/release/debian/pool/main/z/zabbix-release/zabbix-release_latest_7.4+debian13_all.deb
dpkg -i zabbix-release_latest_7.4+debian13_all.deb
rm -f zabbix-release_latest_7.4+debian13_all.deb
echo -e "${GREEN}Zabbix repo OK${RESET}"

wget -q "https://dl.grafana.com/oss/release/grafana_${GRAFANA_VERSION}+security~01_amd64.deb"
dpkg -i "grafana_${GRAFANA_VERSION}+security~01_amd64.deb"
rm -f "grafana_${GRAFANA_VERSION}+security~01_amd64.deb"
echo -e "${GREEN}Grafana pacote OK${RESET}"

echo -ne "Habilitando e iniciando grafana-server... "
systemctl daemon-reload
if ! grep -qE '^\s*http_addr' /etc/grafana/grafana.ini; then
    sed -i '/^\[server\]/a http_addr = 0.0.0.0' /etc/grafana/grafana.ini
fi
if systemctl enable --now grafana-server > /dev/null 2>&1 && systemctl is-active --quiet grafana-server; then
    echo -e "${GREEN}OK${RESET}"
else
    echo -e "${YELLOW}FALHA — veja: journalctl -u grafana-server --no-pager -n 50${RESET}"
fi

# ─────────────────────────────────────────────────────────────
# 3. Atualização do sistema
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Atualizando pacotes do sistema...${RESET}"
apt-get update -y > /dev/null 2>&1
apt-get upgrade -y > /dev/null 2>&1
apt-get dist-upgrade -y > /dev/null 2>&1
echo -e "${GREEN}OK${RESET}"

# ─────────────────────────────────────────────────────────────
# 4. Instalação de pacotes
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Instalando serviços...${RESET}"
pacotes=(
    zabbix-server-mysql zabbix-frontend-php zabbix-apache-conf
    zabbix-sql-scripts zabbix-agent2
    adduser libfontconfig1 musl
    certbot python3-certbot-apache
    mariadb-server mariadb-client
    apache2 apache2-utils libapache2-mod-php
    php php-mysql php-cli php-pear php-gmp php-gd
    php-bcmath php-mbstring php-curl php-xml php-zip
)
for pacote in "${pacotes[@]}"; do
    echo -ne "Verificando/Instalando: $pacote... "
    if dpkg -s "$pacote" > /dev/null 2>&1; then
        echo -e "${GREEN}Já instalado${RESET}"
    else
        if apt-get install -y "$pacote" > /dev/null 2>&1; then
            echo -e "${GREEN}OK${RESET}"
        else
            echo -e "${RED}FAIL${RESET}"
        fi
    fi
done

# ─────────────────────────────────────────────────────────────
# 5. Apache e PHP para Zabbix
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Configurando Apache e PHP para Zabbix...${RESET}"
a2enmod rewrite > /dev/null 2>&1
a2enmod headers > /dev/null 2>&1

cp /etc/apache2/sites-enabled/000-default.conf /etc/apache2/sites-enabled/000-default.conf.bak
cat > /etc/apache2/sites-enabled/000-default.conf <<EOF
<VirtualHost *:80>
    ServerAdmin webmaster@localhost
    DocumentRoot /usr/share/zabbix/ui

    <Directory /usr/share/zabbix/ui>
        Options FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    ErrorLog \${APACHE_LOG_DIR}/zabbix_error.log
    CustomLog \${APACHE_LOG_DIR}/zabbix_access.log combined
</VirtualHost>
EOF
echo -e "${GREEN}OK${RESET}"

sed -i 's/ServerTokens OS/ServerTokens Prod/' /etc/apache2/conf-available/security.conf
sed -i 's/ServerSignature On/ServerSignature Off/' /etc/apache2/conf-available/security.conf
systemctl restart apache2
echo -e "${GREEN}Apache OK${RESET}"

# ─────────────────────────────────────────────────────────────
# 6. MariaDB para Zabbix
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Configurando MariaDB para Zabbix...${RESET}"

echo -ne "Verificando acesso root ao MariaDB... "
exigir_mariadb_root
echo -e "${GREEN}OK${RESET}"

echo -ne "Provisionando banco/usuario zabbix... "
mariadb_root <<EOF
CREATE DATABASE IF NOT EXISTS zabbix CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS 'zabbix'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER 'zabbix'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON zabbix.* TO 'zabbix'@'localhost';
FLUSH PRIVILEGES;
SET GLOBAL log_bin_trust_function_creators = 1;
EOF
echo -e "${GREEN}OK${RESET}"

echo -ne "Importando esquema Zabbix... "
tabelas_settings=$(mariadb_root -N -B \
    -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='zabbix' AND table_name='settings'")
if [ "$tabelas_settings" -eq 0 ]; then
    zcat /usr/share/zabbix/sql-scripts/mysql/server.sql.gz \
        | MYSQL_PWD="$DB_PASS" mariadb --default-character-set=utf8mb4 -uzabbix zabbix
else
    echo -e "${YELLOW}esquema ja presente — importacao pulada (historico preservado)${RESET}"
fi
echo -e "${GREEN}OK${RESET}"

echo -ne "Definindo idioma padrão (pt_BR)... "
MYSQL_PWD="$DB_PASS" mariadb -uzabbix zabbix \
    -e "UPDATE settings SET value_str='pt_BR' WHERE name='default_lang';"
echo -e "${GREEN}OK${RESET}"

mariadb_root <<EOF
SET GLOBAL log_bin_trust_function_creators = 0;
EOF

DB_PASS_SED=${DB_PASS//\\/\\\\}
DB_PASS_SED=${DB_PASS_SED//&/\\&}
DB_PASS_SED=${DB_PASS_SED//#/\\#}

mkdir -p /etc/zabbix/web
cat > /etc/zabbix/web/zabbix.conf.php <<'ZABBIX_CONF_PHP'
<?php
// Zabbix GUI configuration file — gerado por monitoring.sh
global $DB;

$DB['TYPE']                = 'MYSQL';
$DB['SERVER']              = 'localhost';
$DB['PORT']                = '0';
$DB['DATABASE']            = 'zabbix';
$DB['USER']                = 'zabbix';
$DB['PASSWORD']            = '__DBPASS__';
$DB['SCHEMA']              = '';
$DB['CHARSET']             = 'utf8mb4';
$DB['DOUBLE_IEEE754_TOP_BIT'] = '0';
ZABBIX_CONF_PHP
sed -i "s#__DBPASS__#${DB_PASS_SED}#" /etc/zabbix/web/zabbix.conf.php
echo -e "${GREEN}zabbix.conf.php gerado${RESET}"

# ─────────────────────────────────────────────────────────────
# 7. PHP tuning
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Configurando PHP para Zabbix...${RESET}"
sed -i 's/post_max_size = .*/post_max_size = 32M/' /etc/php/*/apache2/php.ini
sed -i 's/max_execution_time = .*/max_execution_time = 300/' /etc/php/*/apache2/php.ini
sed -i 's/max_input_time = .*/max_input_time = 300/' /etc/php/*/apache2/php.ini
echo -e "${GREEN}OK${RESET}"

# ─────────────────────────────────────────────────────────────
# 8. Zabbix Server
# ─────────────────────────────────────────────────────────────

echo -e "${BLUE}>>> Configurando Zabbix Server...${RESET}"
if grep -qE '^[[:space:]]*#?[[:space:]]*DBPassword=' /etc/zabbix/zabbix_server.conf; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*DBPassword=.*|DBPassword=${DB_PASS_SED}|" \
        /etc/zabbix/zabbix_server.conf
else
    printf 'DBPassword=%s\n' "$DB_PASS" >> /etc/zabbix/zabbix_server.conf
fi
echo -e "${GREEN}OK${RESET}"

systemctl restart zabbix-server zabbix-agent2 apache2 grafana-server
echo -e "${GREEN}Zabbix Server + Agent + Apache + Grafana reiniciados${RESET}"

# ─────────────────────────────────────────────────────────────
# 9. Arquivo de credenciais pós-instalação
# ─────────────────────────────────────────────────────────────

INFO_FILE="/root/monitoring_credenciais.txt"
SERVER_IP=""
while read -r pref; do
    ip="${pref%/*}"
    case "$ip" in
        127.*|169.254.*) continue ;;
    esac
    SERVER_IP="$ip"
    break
done < <(ip -4 -o addr show scope global 2>/dev/null \
    | awk '$2 != "lo" && $2 !~ /^(docker|br-|veth|virbr)/ {print $4}')
[ -n "$SERVER_IP" ] || SERVER_IP=$(hostname -I 2>/dev/null | awk '{print $1}')

{
    echo "================================================================"
    echo " SETUP — Informações pós-instalação (monitoramento)"
    echo " Gerado em: $(date '+%Y-%m-%d %H:%M:%S') em $(hostname -f 2>/dev/null || hostname)"
    echo "================================================================"
    echo
    echo "== SERVIDOR =="
    echo "  IP: $SERVER_IP"
    echo
    echo "== ZABBIX  (http://$SERVER_IP/zabbix/) =="
    echo "  Usuário frontend: Admin"
    echo "  Senha frontend  : zabbix   (alterar no primeiro login)"
    echo "  Banco de dados  : zabbix"
    echo "  Usuário BD      : zabbix"
    echo "  Senha BD        : $DB_PASS"
    echo
    echo "== MARIADB (banco Zabbix) =="
    echo "  Usuário: zabbix"
    echo "  Senha  : $DB_PASS"
    echo "  Acesso : mariadb -u zabbix -p${DB_PASS} zabbix"
    echo
    echo "== GRAFANA  (http://$SERVER_IP:3000/) =="
    echo "  Usuário: admin"
    echo "  Senha  : admin   (alterar no primeiro login)"
    echo
    echo "== STATUS DOS SERVIÇOS =="
    for svc in apache2 mariadb zabbix-server zabbix-agent2 grafana-server; do
        printf "  %-15s : %s\n" "$svc" "$(systemctl is-active "$svc" 2>/dev/null)"
    done
    echo
    echo "!! Guarde este arquivo em local seguro, chmod 600 já aplicado. !!"
    echo "================================================================"
} > "$INFO_FILE"
chmod 600 "$INFO_FILE"

echo -e "\n${GREEN}>>> Credenciais pós-instalação salvas em: $INFO_FILE${RESET}"
echo -e "${GREEN}>>> Configuração do monitoring concluída com sucesso!${RESET}"

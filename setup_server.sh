#!/bin/bash
# setup_server.sh — Orquestrador interativo do Setup Server
# Autor: Glledson Olliver https://www.linkedin.com/in/gledsom-oliveira/
# Descrição: Menu interativo (dialog) para provisionamento de servidores ISP

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Carrega módulos
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/ssh_utils.sh"
source "$SCRIPT_DIR/scripts/01-base-system.sh"
source "$SCRIPT_DIR/scripts/02-ssh-security.sh"

# Inicialização
check_root
: > "$APT_LOG"
touch "$LOG_FILE"

# ─────────────────────────────────────────────────────────────
# Execução de serviços modulares
# ─────────────────────────────────────────────────────────────

instalar_servico() {
    local script="$1"
    local label="$2"
    if [ ! -f "$script" ]; then
        warn "$label: script não encontrado — $script"
        return 1
    fi
    log "Iniciando serviço: $label"
    local rc=0
    bash "$script" || rc=$?
    if [ $rc -eq 0 ]; then
        exibir_resultado 0
        log "$label concluído"
    else
        exibir_resultado $rc
        warn "$label falhou (exit $rc)"
    fi
    return "$rc"
}

instalar_servicos() {
    log "Abrindo menu de configuração de serviços"
    local selecao
    selecao=$(dialog --separate-output --title "SETUP :: Configuração de serviços" \
        --checklist "Selecione com ESPAÇO o que deseja executar e confirme com ENTER:" 22 78 8 \
        "MONITORAMENTO"  "Zabbix + Grafana"        OFF \
        "DNS RECURSIVO"  "Unbound + FRR (BGP)"    OFF \
        "DNS REVERSO"    "BIND9 (IPv4 + IPv6 /32)" OFF \
        "NTPSEC"         "NTPsec (UDP/123 + ACL)"  OFF \
        "FTP"            "Pure-FTPd + MariaDB"    OFF \
        "RPKI VALIDADOR" "Routinator (RPKI) + FRR" OFF \
        "RPKI CA"        "Krill (CA)"              OFF \
        3>&1 1>&2 2>&3) || {
            log "Menu de serviços cancelado"
            return 0
        }

    [ -z "$selecao" ] && { log "Nenhum serviço selecionado"; return 0; }

    local item falhas=0
    # Mesma ideia do executar_selecionados: manter o stdin livre para os
    # modulos de servico (dialog, prompts de porta/ASN etc.).
    while IFS= read -r -u 9 item; do
        [ -z "$item" ] && continue
        case "$item" in
            "MONITORAMENTO") instalar_servico "$SCRIPT_DIR/scripts/services/monitoring.sh" "MONITORAMENTO" || falhas=$((falhas + 1)) ;;
            "DNS RECURSIVO")  instalar_servico "$SCRIPT_DIR/scripts/services/dns-recursivo.sh" "DNS RECURSIVO" || falhas=$((falhas + 1)) ;;
            "DNS REVERSO")    instalar_servico "$SCRIPT_DIR/scripts/services/dns-reverso.sh" "DNS REVERSO" || falhas=$((falhas + 1)) ;;
            "NTPSEC")         instalar_servico "$SCRIPT_DIR/scripts/services/ntpsec.sh" "NTPSEC" || falhas=$((falhas + 1)) ;;
            "FTP")            instalar_servico "$SCRIPT_DIR/scripts/services/ftp.sh" "FTP" || falhas=$((falhas + 1)) ;;
            "RPKI VALIDADOR") instalar_servico "$SCRIPT_DIR/scripts/services/rpki-validador.sh" "RPKI VALIDADOR" || falhas=$((falhas + 1)) ;;
            "RPKI CA")        instalar_servico "$SCRIPT_DIR/scripts/services/rpki-ca.sh" "RPKI CA" || falhas=$((falhas + 1)) ;;
        esac
    done 9<<< "$selecao"

    if [ "$falhas" -gt 0 ]; then
        dialog --title "SETUP :: Serviços" \
            --msgbox "Serviços finalizados com $falhas falha(s).\n\nVerifique o log: $LOG_FILE" 9 64
        log "Serviços finalizados com $falhas falha(s)"
    else
        dialog --title "SETUP :: Serviços" \
            --msgbox "Serviços concluídos.\n\nLog completo: $LOG_FILE" 9 60
        log "Serviços finalizados"
    fi
}

# ─────────────────────────────────────────────────────────────
# Menus (categoria -> submenu)
# ─────────────────────────────────────────────────────────────

mostrar_menu() {
    dialog --title "SETUP :: Setup do servidor" \
        --menu "Escolha uma categoria:" 16 58 5 \
        "PREPARAR"  "Sources, upgrade, pacotes e ambiente" \
        "SSH"       "Porta, chave e banners" \
        "SERVICOS"  "Zabbix, DNS, NTP, FTP e RPKI" \
        "LIMPEZA"   "Remover temporários" \
        "SAIR"      "Encerrar" \
        3>&1 1>&2 2>&3
}

menu_preparar() {
    dialog --separate-output --title "SETUP :: Preparar" \
        --checklist "Selecione com ESPAÇO e confirme com ENTER:" 18 72 6 \
        "SOURCES"   "Atualizar sources.list (trixie)"      OFF \
        "UPDATE"    "Atualizar sistema"                    OFF \
        "PACOTES"   "Instalar pacotes essenciais"          OFF \
        "BASHCOMP"  "Ativar bash-completion global"        OFF \
        "VIM"       "Configurar vim"                       OFF \
        "BASHRC"    "Aliases e prompt do root"             OFF \
        3>&1 1>&2 2>&3
}

menu_ssh() {
    dialog --separate-output --title "SETUP :: SSH" \
        --checklist "Selecione com ESPAÇO e confirme com ENTER:" 16 72 4 \
        "SSH"       "Configurar SSH (informe a porta)"     OFF \
        "SSHKEY"    "Adicionar chave pública ao root"      OFF \
        "BANNERPRE" "Banner pré-login (/etc/issue.net)"    OFF \
        "BANNERPOS" "Banner pós-login dinâmico"            OFF \
        3>&1 1>&2 2>&3
}

executar_selecionados() {
    local item
    # Le a lista no fd 9 para nao consumir o stdin: os modulos chamados aqui
    # precisam do terminal (dialog/read) e herdariam EOF de um here-string.
    while IFS= read -r -u 9 item; do
        [ -z "$item" ] && continue
        case "$item" in
            SOURCES)   atualizar_sources_list ;;
            UPDATE)    atualizar_sistema ;;
            SSH)       solicitar_porta_ssh; configurar_ssh ;;
            PACOTES)   instalar_pacotes ;;
            BASHCOMP)  configurar_bash_completion_global ;;
            VIM)       configurar_vim ;;
            BASHRC)    configurar_bashrc_root ;;
            SSHKEY)    adicionar_chave_ssh_root ;;
            BANNERPRE) configurar_banner_pre_login ;;
            BANNERPOS) configurar_banner_pos_login ;;
            SERVICOS)  instalar_servicos ;;
            LIMPEZA)   rm -f "$APT_LOG"; log "Temporários removidos" ;;
        esac
    done 9<<< "$1"
}

executar_categoria() {
    local categoria="$1" selecao

    case "$categoria" in
        PREPARAR)
            selecao=$(menu_preparar) || return 0
            executar_selecionados "$selecao"
            ;;
        SSH)
            selecao=$(menu_ssh) || return 0
            executar_selecionados "$selecao"
            ;;
        SERVICOS)
            instalar_servicos
            ;;
        LIMPEZA)
            rm -f "$APT_LOG"
            log "Temporários removidos"
            ;;
    esac
}

# ─────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────

main() {
    checar_dependencias

    local opcao
    while true; do
        if ! opcao=$(mostrar_menu); then
            echo "Cancelado pelo usuário."
            exit 0
        fi

        [ "$opcao" = "SAIR" ] && break
        executar_categoria "$opcao"
    done

    dialog --title "SETUP :: Setup concluído" \
        --msgbox "✅ Tudo pronto!\n\nLog: $LOG_FILE" 10 60
}

main "$@"

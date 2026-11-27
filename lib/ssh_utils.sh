#!/bin/bash
# lib/ssh_utils.sh — Funções auxiliares de configuração SSH
# Autor: Glledson Olliver

SSH_PORT="${SSH_PORT:-29019}"

# Valida e normaliza a porta (evita octal em entradas como 080).
# Retorna 0 e imprime o valor em stdout quando valida; 1 caso contrario.
validar_porta_ssh() {
    local porta="$1" dec

    [[ "$porta" =~ ^[0-9]+$ ]] || return 1
    (( ${#porta} <= 5 )) || return 1

    dec=$((10#$porta))
    (( dec >= 1 && dec <= 65535 )) || return 1

    printf '%s' "$dec"
}

# Pergunta a porta SSH no menu interativo. O valor atual e o padrao do dialog;
# cancelar o prompt mantem o valor vigente (inclusive o vindo do ambiente).
solicitar_porta_ssh() {
    local porta porta_normalizada

    while true; do
        porta=$(dialog --title "SETUP :: SSH" \
            --inputbox "Informe a porta SSH (1-65535):" 9 50 "$SSH_PORT" \
            3>&1 1>&2 2>&3) || {
                log "Prompt de porta SSH cancelado — mantendo $SSH_PORT"
                return 0
            }

        [ -z "$porta" ] && porta="$SSH_PORT"

        if porta_normalizada=$(validar_porta_ssh "$porta"); then
            SSH_PORT="$porta_normalizada"
            log "Porta SSH selecionada: $SSH_PORT"
            return 0
        fi

        dialog --title "SETUP :: SSH" \
            --msgbox "Porta invalida: ${porta}\nUse um numero entre 1 e 65535." 8 50 || true
    done
}

set_sshd_option() {
    local ssh_config="/etc/ssh/sshd_config"
    local option="$1"
    local value="$2"
    if grep -qE "^\s*${option}\s+" "$ssh_config"; then
        sed -ri "s|^\s*${option}\s+.*|${option} ${value}|g" "$ssh_config"
    else
        echo "${option} ${value}" >> "$ssh_config"
    fi
}

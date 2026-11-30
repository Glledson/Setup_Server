#!/bin/bash
# install.sh — Bootstrap: clona o repositório e executa o setup
# Uso: bash -c "$(curl -fsSL https://raw.githubusercontent.com/Glledson/Setup_Server/main/install.sh)"
# Todas as telas do bootstrap usam dialog quando há terminal interativo.
set -euo pipefail

REPO_URL="https://github.com/Glledson/Setup_Server.git"
CLONE_DIR="/root/Setup_Server"

# Só usa dialog quando há TTY; em pipe/CI mantém saída em texto.
ui_tty() {
    command -v dialog > /dev/null 2>&1 && [ -t 0 ]
}

ui_msg() {
    local titulo="$1" texto="$2" fallback="$3"
    if ui_tty; then
        dialog --title "$titulo" --msgbox "$texto" 9 64 || true
    else
        printf '%s\n' "$fallback"
    fi
}

ui_info() {
    local titulo="$1" texto="$2" fallback="$3"
    if ui_tty; then
        dialog --title "$titulo" --infobox "$texto" 5 64 || true
    else
        printf '%s\n' "$fallback"
    fi
}

garantir_dialog() {
    if ! command -v dialog > /dev/null 2>&1; then
        printf 'Instalando dialog (necessário para as telas do setup)...\n'
        apt-get update -y > /dev/null 2>&1
        apt-get install -y dialog > /dev/null 2>&1
    fi
}

cleanup() {
    cd / || true
    rm -rf "$CLONE_DIR"
    ui_msg "Setup Server" \
        "Repositório temporário removido:\n$CLONE_DIR" \
        "Repositório removido: $CLONE_DIR"
}

if [ "$EUID" -ne 0 ]; then
    ui_msg "Setup Server" \
        "Execute este script como root." \
        "Execute este script como root."
    exit 1
fi

garantir_dialog
trap cleanup EXIT

ui_info "Setup Server" "Baixando Setup Server..." "Baixando Setup Server..."

if ! command -v git > /dev/null 2>&1; then
    ui_info "Setup Server" "Instalando git..." "Instalando git..."
    apt-get update -y > /dev/null 2>&1
    apt-get install -y git > /dev/null 2>&1
fi

rm -rf "$CLONE_DIR"

if ! git clone --depth 1 "$REPO_URL" "$CLONE_DIR"; then
    ui_msg "Setup Server" \
        "Falha ao clonar $REPO_URL" \
        "Falha ao clonar $REPO_URL"
    exit 1
fi

cd "$CLONE_DIR"
chmod +x setup_server.sh

ui_info "Setup Server" "Iniciando o setup interativo..." "Iniciando o setup interativo..."
bash setup_server.sh "$@"

#!/usr/bin/env bash
# Prepara o xtool para compilar e instalar o noxxie no iPhone. Pode rodar de
# novo a qualquer momento: pula o que já está pronto.
#
#   ./scripts/setup.sh                 procura o Xcode*.xip em ~/Downloads
#   ./scripts/setup.sh caminho/Xcode.xip
#
# O que não dá para automatizar (exigência da Apple):
#   - o download do Xcode.xip, que exige login no site da Apple. O script abre a
#     página e espera o arquivo aparecer em ~/Downloads;
#   - o login no Apple ID, que o xtool pede uma vez para assinar o app.
set -euo pipefail
cd "$(dirname "$0")/.."

XCODE_PAGE="https://developer.apple.com/download/all/?q=Xcode"
DOWNLOADS="${XDG_DOWNLOAD_DIR:-$HOME/Downloads}"

step() { printf '\n\033[1;32m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31merro:\033[0m %s\n' "$*" >&2; exit 1; }

# 1. Swift e xtool
step "Swift e xtool"
[[ -f "$HOME/.local/share/swiftly/env.sh" ]] || fail "swiftly não encontrado em ~/.local/share/swiftly"
# shellcheck disable=SC1091
. "$HOME/.local/share/swiftly/env.sh"
command -v xtool >/dev/null || fail "xtool não está no PATH (~/.local/bin/xtool)"
# O xtool empacota o app com `zip` antes de instalar no iPhone.
command -v zip >/dev/null || fail "falta o zip: sudo pacman -S zip"
./scripts/fix-swift-arch.sh
swift --version 2>/dev/null | head -1
xtool --version

# 2. SDK do iOS, extraído do Xcode.xip
step "SDK do iOS"
if xtool sdk status 2>/dev/null | grep -qi "not installed"; then
  xip="${1:-}"
  find_xip() { ls -t "$DOWNLOADS"/Xcode*.xip 2>/dev/null | head -1; }
  [[ -n "$xip" ]] || xip="$(find_xip)"
  if [[ -z "$xip" ]]; then
    echo "Baixe o Xcode (.xip) com seu Apple ID na página que vai abrir."
    echo "Este script continua sozinho quando o download terminar em $DOWNLOADS."
    xdg-open "$XCODE_PAGE" >/dev/null 2>&1 || echo "Abra: $XCODE_PAGE"
    until xip="$(find_xip)" && [[ -n "$xip" ]]; do sleep 5; done
  fi
  # Espera o navegador terminar de gravar (tamanho estável e sem .part/.crdownload).
  echo "Aguardando o download de $(basename "$xip") terminar…"
  last=-1
  while :; do
    size=$(stat -c %s "$xip")
    if [[ "$size" == "$last" ]] && ! ls "$xip".part "$xip".crdownload "$DOWNLOADS"/*.crdownload >/dev/null 2>&1; then break; fi
    last=$size
    sleep 10
  done
  echo "Instalando o SDK a partir de $xip (leva alguns minutos)…"
  xtool sdk install "$xip"
else
  echo "Já instalado."
fi
xtool sdk status

# 3. Apple ID, para assinar o app
step "Conta da Apple"
if xtool auth status 2>/dev/null | grep -qi "logged out"; then
  echo "Escolha 'Password' para um Apple ID gratuito (o app vale 7 dias) ou"
  echo "'API Key' se tiver o Apple Developer Program."
  xtool auth login
else
  xtool auth status
fi

# 4. iPhone
step "iPhone"
# O usbmuxd só sobe (via udev) quando um iPhone é conectado; sem ele o
# `xtool devices` fica esperando, daí o timeout.
if devices="$(timeout 10 xtool devices 2>/dev/null)" && [[ -n "$devices" ]]; then
  echo "$devices"
else
  echo "Nenhum iPhone conectado. Conecte pelo USB, desbloqueie e toque em \"Confiar\"."
fi

step "Pronto. Para compilar e abrir o app no iPhone: xtool dev"

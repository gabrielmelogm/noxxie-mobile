#!/usr/bin/env bash
# O Swift para Linux é compilado para Ubuntu e procura bibliotecas com nomes
# que o Arch não tem:
#   libncurses.so.6 -> no Arch é libncursesw.so.6
#   libxml2.so.2    -> o Arch atual tem libxml2.so.16; instale `libxml2-legacy`
# Cria os links dentro do próprio toolchain (no RUNPATH dos binários), sem sudo
# e sem LD_LIBRARY_PATH. Rode de novo depois de instalar outro toolchain.
set -euo pipefail

toolchain="$(swiftly use --print-location)"
lib="$toolchain/usr/lib"
echo "toolchain: $toolchain"

ln -sf /usr/lib/libncursesw.so.6 "$lib/swift/linux/libncurses.so.6"
ln -sf /usr/lib/libncursesw.so.6 "$lib/libncurses.so.6"
echo "ok: libncurses.so.6"

if [[ -e /usr/lib/libxml2.so.2 ]]; then
  # libxml2-legacy instalado: remove links antigos para usar a biblioteca certa.
  rm -f "$lib/libxml2.so.2" "$lib/swift/linux/libxml2.so.2"
  echo "ok: libxml2.so.2 (libxml2-legacy)"
else
  # Funciona, mas o carregador avisa "no version information available".
  ln -sf /usr/lib/libxml2.so.16 "$lib/libxml2.so.2"
  ln -sf /usr/lib/libxml2.so.16 "$lib/swift/linux/libxml2.so.2"
  echo "aviso: libxml2.so.2 apontando para libxml2.so.16."
  echo "       Para tirar os avisos: sudo pacman -S libxml2-legacy && $0"
fi

#!/usr/bin/env bash
# Compila o .ipa de produção em xtool/Noxxie.ipa, com o push de produção.
# Sai sem a assinatura de distribuição: assinar e enviar ao App Store Connect
# são passos à parte (veja o README).
#
#   ./scripts/build-store.sh <número do build>
set -euo pipefail
cd "$(dirname "$0")/.."

build="${1:-}"
[[ "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Uso: $0 <número do build> (maior que o último enviado)" >&2; exit 2; }

plist=Resources/Info.plist
entitlements=Resources/Noxxie.entitlements
backup="$(mktemp -d)"
cp "$plist" "$entitlements" "$backup/"
# Os arquivos do repositório continuam com os valores de desenvolvimento.
trap 'cp "$backup/Info.plist" "$plist"; cp "$backup/Noxxie.entitlements" "$entitlements"; rm -r "$backup"' EXIT

sed -i.bak '/<key>aps-environment<\/key>/{n;s/development/production/;}' "$entitlements"
sed -i.bak "/<key>CFBundleVersion<\/key>/{n;s/<string>.*<\/string>/<string>$build<\/string>/;}" "$plist"
rm -f "$entitlements.bak" "$plist.bak"
grep -q '<string>production</string>' "$entitlements"
grep -q "<string>$build</string>" "$plist"

xtool dev build --configuration release --ipa

#!/usr/bin/env bash
# Roda os testes do NoxxieKit (modelos, REST, realtime, PKCE) no Linux ou macOS,
# sem o SDK do iOS.
set -euo pipefail
cd "$(dirname "$0")/.."
NOXXIE_KIT_ONLY=1 swift test "$@"

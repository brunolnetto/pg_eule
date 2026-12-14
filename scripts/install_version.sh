#!/bin/bash
# ==============================================================================
# Instala o script de uma versão antiga da extensão (para testar upgrades)
# ==============================================================================
#   scripts/install_version.sh 0.2.0 [pg_config]
#
# Gera sql/pg_eule--<versão>.sql a partir da tag v<versão> (git archive) e o copia
# para $(pg_config --sharedir)/extension. Se o diretório for do root, SUDO=sudo
# (só a cópia roda com sudo; o git roda como o usuário).
# ==============================================================================
set -euo pipefail
VERSION="${1:?uso: install_version.sh <versão> [pg_config]}"
PG_CONFIG="${2:-pg_config}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

git -C "$ROOT" archive "v$VERSION" | tar -x -C "$TMP"
bash "$TMP/scripts/build_extension.sh" "$TMP" > "$TMP/pg_eule--$VERSION.sql"
${SUDO:-} install -m 644 "$TMP/pg_eule--$VERSION.sql" "$("$PG_CONFIG" --sharedir)/extension/"
echo "instalado: pg_eule--$VERSION.sql"

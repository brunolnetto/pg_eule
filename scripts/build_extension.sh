#!/bin/bash
# ==============================================================================
# Gera o script da extensão (CREATE EXTENSION pg_eule) a partir dos módulos
# ==============================================================================
#   scripts/build_extension.sh [raiz-do-projeto] > sql/pg_eule--<versão>.sql
#
# Concatena os arquivos incluídos (\ir) por pg_eule.sql, na mesma ordem, e no fim
# marca as tabelas de dados para o pg_dump (pg_extension_config_dump), que só é
# válido dentro do script de uma extensão.
# ==============================================================================
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(dirname "$SCRIPT_DIR")}"

echo '\echo Use "CREATE EXTENSION pg_eule" to load this file. \quit'
n=0
while read -r cmd file; do
    [[ "$cmd" == '\ir' ]] || continue
    echo
    echo "-- >>> $file"
    cat "$ROOT/$file"
    n=$((n + 1))
done < "$ROOT/pg_eule.sql"
if [[ $n -eq 0 ]]; then echo "build_extension: nenhum \\ir em pg_eule.sql" >&2; exit 1; fi
cat <<'SQL'

-- >>> pg_dump: os dados do usuário entram no dump. O cache (eule.region) fica de fora:
-- o restore recarrega membership, os triggers marcam as coleções stale e o cache
-- seria ignorado de qualquer forma (eule.refresh_all() o refaz).
SELECT pg_catalog.pg_extension_config_dump('eule.collection', '');
SELECT pg_catalog.pg_extension_config_dump('eule.membership', '');
SQL

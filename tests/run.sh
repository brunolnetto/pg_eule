#!/bin/bash
# ==============================================================================
# Suíte de testes do pg_eule
# ==============================================================================
#   1. Cria um banco de teste limpo (TEST_DB, padrão eule_test)
#   2. Instala o pg_eule (INSTALL=script: pg_eule.sql; INSTALL=extension: CREATE
#      EXTENSION pg_eule, que exige `make install` antes)
#   3. Executa cada tests/test_*.sh (ou os passados como argumento)
#   4. INSTALL=extension: DROP EXTENSION tem de remover o schema eule inteiro
#
#   PSQL="psql -h localhost -U postgres -d postgres" tests/run.sh
#   tests/run.sh tests/test_diagram.sh       # um arquivo
#   KEEP_DB=1 tests/run.sh                   # mantém o banco para inspeção
#
# Requer um papel com CREATEDB.
# ==============================================================================
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$TESTS_DIR")"
BASE_PSQL="${PSQL:-psql -d postgres}"
TEST_DB="${TEST_DB:-eule_test}"
INSTALL="${INSTALL:-script}"
# Sem NOTICEs de DROP ... IF EXISTS na saída
export PGOPTIONS="${PGOPTIONS:-} -c client_min_messages=warning"

admin() { $BASE_PSQL -X -q -v ON_ERROR_STOP=1 "$@"; }
export PSQL="$BASE_PSQL -d $TEST_DB"
tdb() { $PSQL -X -q -v ON_ERROR_STOP=1 "$@"; }

echo "==============================================="
echo "   TESTES PG_EULE (banco: $TEST_DB, instalação: $INSTALL)"
echo "==============================================="

admin -c "DROP DATABASE IF EXISTS $TEST_DB WITH (FORCE)" >/dev/null || exit 1
admin -c "CREATE DATABASE $TEST_DB" >/dev/null || exit 1

case "$INSTALL" in
    script)    tdb -f "$PROJECT_ROOT/pg_eule.sql" >/dev/null || { echo "instalação por script falhou"; exit 1; } ;;
    extension) tdb -c "CREATE EXTENSION pg_eule" >/dev/null || { echo "CREATE EXTENSION falhou (make install?)"; exit 1; } ;;
    *)         echo "INSTALL deve ser script ou extension"; exit 1 ;;
esac
# A instalação por script é idempotente: rodar de novo não pode falhar
if [[ "$INSTALL" == script ]]; then
    tdb -f "$PROJECT_ROOT/pg_eule.sql" >/dev/null || { echo "reinstalação por script falhou"; exit 1; }
fi

if [[ $# -gt 0 ]]; then FILES=("$@"); else FILES=("$TESTS_DIR"/test_*.sh); fi

FAILED=()
for f in "${FILES[@]}"; do
    echo
    echo "── $(basename "$f")"
    bash "$f" || FAILED+=("$(basename "$f")")
done

if [[ "$INSTALL" == extension ]]; then
    echo
    echo "── DROP EXTENSION"
    tdb -c "DROP EXTENSION pg_eule" >/dev/null
    left=$($PSQL -X -At -c "SELECT count(*) FROM pg_namespace WHERE nspname = 'eule'")
    if [[ "$left" == 0 ]]; then echo "    ✅ schema eule removido"
    else echo "    ❌ schema eule sobrou após DROP EXTENSION"; FAILED+=("drop_extension"); fi
fi

[[ "${KEEP_DB:-0}" == 1 ]] || admin -c "DROP DATABASE IF EXISTS $TEST_DB WITH (FORCE)" >/dev/null

echo
echo "==============================================="
if [[ ${#FAILED[@]} -eq 0 ]]; then echo "   ✅ TODOS OS TESTES PASSARAM"; exit 0
else printf '   ❌ falharam: %s\n' "${FAILED[@]}"; exit 1; fi

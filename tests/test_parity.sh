#!/bin/bash
# Paridade com a lib Python eule (pip install eule): conjuntos aleatórios, mesmo
# diagrama e mesmas fronteiras. Pulado se a lib não estiver instalada.
source "$(dirname "$0")/lib.sh"
PYTHON="${PYTHON:-python3}"
SEED="${PARITY_SEED:-42}"; CASES="${PARITY_CASES:-50}"

if ! $PYTHON -c "import eule" 2>/dev/null; then
    echo "    ⏭  lib Python eule ausente ($PYTHON); paridade não verificada"
    exit 0
fi

section "diagram(jsonb) e boundaries = lib Python eule ($CASES casos, seed $SEED)"
JSON=$($PYTHON "$(dirname "$0")/parity.py" "$SEED" "$CASES") || { fail "parity.py falhou"; finish; }
sql "SELECT eule.drop_collection('t_parity')" >/dev/null

# Compara no banco: para cada caso, regiões e fronteiras como jsonb
mismatch=$(value "
WITH c AS (
    SELECT ord, x->'input' AS input, x->'regions' AS want_r, x->'boundaries' AS want_b
    FROM jsonb_array_elements('${JSON//\'/\'\'}'::jsonb->'cases') WITH ORDINALITY t(x, ord)
)
SELECT string_agg(ord::text, ',') FROM c
WHERE c.want_r IS DISTINCT FROM
      (SELECT jsonb_object_agg(d.region_key, to_jsonb(d.elements)) FROM eule.diagram(c.input) d)")
if [[ -z "$mismatch" ]]; then pass "regiões idênticas em todos os casos"
else fail "regiões diferentes nos casos: $mismatch"; fi

# Fronteiras: carrega cada caso como coleção e compara
bad=""
for i in $(seq 0 $((CASES - 1))); do
    got=$(value "
        SELECT eule.drop_collection('t_parity');
        INSERT INTO eule.membership
        SELECT 't_parity', j.key, e FROM jsonb_each('${JSON//\'/\'\'}'::jsonb->'cases'->$i->'input') j,
               jsonb_array_elements_text(j.value) e;
        SELECT ('${JSON//\'/\'\'}'::jsonb->'cases'->$i->'boundaries')
             = (SELECT jsonb_object_agg(set_key, to_jsonb(neighbors)) FROM eule.boundaries('t_parity'))" | tail -1)
    [[ "$got" == t ]] || bad+="$i "
done
if [[ -z "$bad" ]]; then pass "fronteiras idênticas em todos os casos"
else fail "fronteiras diferentes nos casos: $bad"; fi

sql "SELECT eule.drop_collection('t_parity')" >/dev/null
finish

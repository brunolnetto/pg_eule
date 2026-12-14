#!/bin/bash
# Paridade com a lib Python eule (pip install "eule>=2"): conjuntos aleatórios, mesmo
# diagrama e mesmas fronteiras, inclusive com mais de 64 conjuntos. Pulado se a lib
# não estiver instalada. A eule 1.x erra acima de 30 conjuntos: exige a 2.0 ou mais nova.
source "$(dirname "$0")/lib.sh"
PYTHON="${PYTHON:-python3}"
SEED="${PARITY_SEED:-42}"; CASES="${PARITY_CASES:-50}"

if ! $PYTHON -c "import importlib.metadata as m, sys; sys.exit(int(m.version('eule').split('.')[0]) < 2)" 2>/dev/null; then
    echo "    ⏭  lib Python eule>=2 ausente ($PYTHON); paridade não verificada"
    exit 0
fi

section "diagram(jsonb) e boundaries = lib Python eule ($CASES casos, seed $SEED)"
JSON=$($PYTHON "$(dirname "$0")/parity.py" "$SEED" "$CASES") || { fail "parity.py falhou"; finish; }

# Os casos vão para uma tabela via stdin (o JSON pode passar do limite de argumentos)
$PSQL -X -q -v ON_ERROR_STOP=1 >/dev/null <<SQL || { fail "carga dos casos falhou"; finish; }
DROP TABLE IF EXISTS parity_cases;
CREATE TABLE parity_cases (ord int PRIMARY KEY, input jsonb, regions jsonb, boundaries jsonb);
INSERT INTO parity_cases
SELECT t.ord - 1, t.x->'input', t.x->'regions', t.x->'boundaries'
FROM jsonb_array_elements(\$json\$${JSON}\$json\$::jsonb->'cases') WITH ORDINALITY AS t (x, ord);
SQL
expect_value "casos carregados" "$CASES" "SELECT count(*) FROM parity_cases"

mismatch=$(value "
    SELECT string_agg(p.ord::text, ',' ORDER BY p.ord) FROM parity_cases p
    WHERE p.regions IS DISTINCT FROM
          (SELECT jsonb_object_agg(d.region_key, to_jsonb(d.elements)) FROM eule.diagram(p.input) d)")
if [[ -z "$mismatch" ]]; then pass "regiões idênticas em todos os casos"
else fail "regiões diferentes nos casos: $mismatch"; fi

# Fronteiras: carrega cada caso como coleção (eule.load) e compara
bad=""
for i in $(seq 0 $((CASES - 1))); do
    got=$(value "
        SELECT eule.drop_collection('t_parity');
        SELECT eule.load('t_parity', \$\$
            SELECT j.key, e FROM parity_cases p, jsonb_each(p.input) j, jsonb_array_elements_text(j.value) e
            WHERE p.ord = $i \$\$);
        SELECT p.boundaries = (SELECT jsonb_object_agg(set_key, to_jsonb(neighbors)) FROM eule.boundaries('t_parity'))
        FROM parity_cases p WHERE p.ord = $i" | tail -1)
    [[ "$got" == t ]] || bad+="$i "
done
if [[ -z "$bad" ]]; then pass "fronteiras idênticas em todos os casos"
else fail "fronteiras diferentes nos casos: $bad"; fi

sql "SELECT eule.drop_collection('t_parity'); DROP TABLE parity_cases" >/dev/null
finish

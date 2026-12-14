#!/bin/bash
# Diagrama ad hoc: eule.diagram(jsonb) e eule.diagram_of(query)
source "$(dirname "$0")/lib.sh"

ABC='{"A": [1,2,3,4], "B": [2,3,5,6], "C": [3,4,6,7]}'

section "diagram(jsonb): exemplo A/B/C"
expect_value "regiões, da maior interseção para a menor" \
"A,B,C|{3}
A,B|{2}
A,C|{4}
B,C|{6}
A|{1}
B|{5}
C|{7}" \
"SELECT region_key, elements FROM eule.diagram('$ABC')"

expect_value "literal sem cast resolve para jsonb" "7" \
"SELECT count(*) FROM eule.diagram('$ABC')"

section "invariantes da partição"
expect_true "cada elemento está em exatamente uma região" \
"SELECT bool_and(n = 1) FROM (SELECT e, count(*) n FROM eule.diagram('$ABC') d, unnest(d.elements) e GROUP BY e) x"
expect_true "união das regiões que contêm A = A" \
"SELECT array_agg(e ORDER BY e::int) = '{1,2,3,4}' FROM eule.diagram('$ABC') d, unnest(d.elements) e WHERE 'A' = ANY (d.sets)"
expect_true "element_count = cardinalidade de elements" \
"SELECT bool_and(element_count = cardinality(elements)) FROM eule.diagram('$ABC')"

section "casos de borda"
expect_value "objeto vazio: nenhuma região" "0" "SELECT count(*) FROM eule.diagram('{}')"
expect_value "conjunto vazio não gera região" "A|{1}" \
"SELECT region_key, elements FROM eule.diagram('{\"A\": [1], \"B\": []}')"
expect_value "elementos repetidos contam uma vez" "A|1" \
"SELECT region_key, element_count FROM eule.diagram('{\"A\": [1, 1, \"1\"]}')"
expect_value "null em array é ignorado" "A|1" \
"SELECT region_key, element_count FROM eule.diagram('{\"A\": [1, null]}')"
expect_value "conjuntos idênticos formam uma única região" "A,B|{x,y}" \
"SELECT region_key, elements FROM eule.diagram('{\"A\": [\"x\",\"y\"], \"B\": [\"y\",\"x\"]}')"
expect_value "chave com vírgula: sets continua sem ambiguidade" '{"a,b",c}' \
"SELECT sets FROM eule.diagram('{\"a,b\": [1], \"c\": [1]}')"
expect_error "rejeita array no topo" "expected a JSON object" "SELECT * FROM eule.diagram('[1,2]')"
expect_error "rejeita conjunto que não é array" 'set "B" is not a JSON array' \
"SELECT * FROM eule.diagram('{\"A\": [1], \"B\": 2}')"
expect_error "rejeita NULL" "expected a JSON object" "SELECT * FROM eule.diagram(NULL)"

section "diagram_of(query)"
expect_value "consulta qualquer, tipos não-text" \
"even,small|{2}
even|{4}
small|{1,3}" \
"SELECT region_key, elements FROM eule.diagram_of(\$\$
    SELECT CASE WHEN i % 2 = 0 THEN 'even' END, i FROM generate_series(1, 4) i
    UNION ALL SELECT 'small', i FROM generate_series(1, 3) i \$\$)"
expect_value "colunas extras são ignoradas" "s|{1}" \
"SELECT region_key, elements FROM eule.diagram_of('SELECT ''s'', 1, ''extra''')"
expect_true "igual a diagram(jsonb) no exemplo A/B/C" \
"SELECT (SELECT array_agg(d ORDER BY d) FROM eule.diagram('$ABC') d)
      = (SELECT array_agg(d ORDER BY d) FROM eule.diagram_of(\$\$
            SELECT k, e FROM jsonb_each('$ABC') j(k, v), jsonb_array_elements_text(v) e \$\$) d)"
expect_error "rejeita NULL" "must not be NULL" "SELECT * FROM eule.diagram_of(NULL)"
expect_error "erro de sintaxe da consulta aparece" "syntax error" "SELECT * FROM eule.diagram_of('SELEC 1')"

finish

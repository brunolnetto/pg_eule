#!/bin/bash
# Coleções: escrita, invalidação (stale) e cache de regiões
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_col,t_copy,t_other}'::text[]) c" >/dev/null

section "add / remove"
expect_value "add devolve quantos pares eram novos" "4" "SELECT eule.add('t_col', 'A', '{1,2,3,4}')"
expect_value "add repetido não duplica" "1" "SELECT eule.add('t_col', 'A', '{4,5,NULL}')"
expect_ok "mais conjuntos" "SELECT eule.add('t_col', 'B', '{2,3,5,6}'), eule.add('t_col', 'C', '{3,4,6,7}')"
expect_value "remove elementos" "1" "SELECT eule.remove('t_col', 'A', '{5,99}')"
expect_value "coleção nasce stale" "t" "SELECT stale FROM eule.collection WHERE name = 't_col'"
expect_error "add exige set_key" "must not be NULL" "SELECT eule.add('t_col', NULL, '{1}')"

section "regions: live enquanto stale"
expect_value "7 regiões calculadas na hora" "7" "SELECT count(*) FROM eule.regions('t_col')"
expect_value "cache vazio enquanto stale" "0" "SELECT count(*) FROM eule.region WHERE collection = 't_col'"

section "refresh"
expect_value "refresh devolve o número de regiões" "7" "SELECT eule.refresh('t_col')"
expect_value "coleção em dia após refresh" "f" "SELECT stale FROM eule.collection WHERE name = 't_col'"
expect_value "view collections" "t_col|3|7|12|7|f" \
"SELECT name, sets, elements, memberships, cached_regions, stale FROM eule.collections WHERE name = 't_col'"
expect_true "cache = cálculo ao vivo" \
"SELECT (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_col') r)
      = (SELECT array_agg(r ORDER BY r) FROM eule._live_regions('t_col') r)"

section "invalidação"
expect_ok "escrita direta em membership" "INSERT INTO eule.membership VALUES ('t_col', 'D', '7')"
expect_value "INSERT direto marca stale" "t" "SELECT stale FROM eule.collection WHERE name = 't_col'"
expect_value "regions já reflete a mudança" "C,D|{7}" \
"SELECT region_key, elements FROM eule.regions('t_col') WHERE 'D' = ANY (sets)"
sql "SELECT eule.refresh('t_col')" >/dev/null
expect_ok "UPDATE direto" "UPDATE eule.membership SET set_key = 'E' WHERE collection = 't_col' AND set_key = 'D'"
expect_value "UPDATE marca stale" "t" "SELECT stale FROM eule.collection WHERE name = 't_col'"
sql "SELECT eule.refresh('t_col')" >/dev/null
expect_ok "DELETE direto" "DELETE FROM eule.membership WHERE collection = 't_col' AND set_key = 'E'"
expect_value "DELETE marca stale" "t" "SELECT stale FROM eule.collection WHERE name = 't_col'"
expect_ok "COPY cria a coleção" "COPY eule.membership FROM PROGRAM 'printf \"t_copy\tX\t1\nt_copy\tY\t1\n\"'"
expect_value "coleção criada pelo trigger" "X,Y|{1}" "SELECT region_key, elements FROM eule.regions('t_copy')"
expect_ok "escrita em outra coleção" "SELECT eule.refresh('t_col'), eule.add('t_other', 'A', '{1}')"
expect_value "não invalida as demais" "f" "SELECT stale FROM eule.collection WHERE name = 't_col'"

section "refresh_all"
expect_value "só as stale" "t_copy|1
t_other|1" "SELECT * FROM eule.refresh_all()"
expect_value "todas" "3" "SELECT count(*) FROM eule.refresh_all(only_stale => false) WHERE collection LIKE 't\_%'"

section "remove conjunto inteiro / drop"
expect_value "remove sem elements apaga o conjunto" "4" "SELECT eule.remove('t_col', 'C')"
expect_value "drop_collection" "t" "SELECT eule.drop_collection('t_col')"
expect_value "drop apaga membership e cache" "0|0|0" \
"SELECT (SELECT count(*) FROM eule.membership WHERE collection = 't_col'),
        (SELECT count(*) FROM eule.region WHERE collection = 't_col'),
        (SELECT count(*) FROM eule.collection WHERE name = 't_col')"
expect_value "drop de coleção inexistente" "f" "SELECT eule.drop_collection('t_col')"
expect_error "regions de coleção inexistente" 'collection "t_col" does not exist' "SELECT * FROM eule.regions('t_col')"
expect_error "refresh de coleção inexistente" 'collection "t_col" does not exist' "SELECT eule.refresh('t_col')"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_copy,t_other}'::text[]) c" >/dev/null
finish

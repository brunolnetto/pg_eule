#!/bin/bash
# Coleções: add / remove / load / drop, view membership e collections
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_col,t_load,t_other}'::text[]) c" >/dev/null

section "add / remove"
expect_value "add devolve quantas pertinências eram novas" "4" "SELECT eule.add('t_col', 'A', '{1,2,3,4}')"
expect_value "add repetido não duplica (NULL ignorado)" "1" "SELECT eule.add('t_col', 'A', '{4,5,NULL}')"
expect_ok "mais conjuntos" "SELECT eule.add('t_col', 'B', '{2,3,5,6}'), eule.add('t_col', 'C', '{3,4,6,7}')"
expect_value "remove elementos (inexistente ignorado)" "1" "SELECT eule.remove('t_col', 'A', '{5,99}')"
expect_value "elemento continua nos outros conjuntos" "5|{B}" "SELECT * FROM eule.locate('t_col', '{5}')"
expect_value "elemento sem conjuntos some" "1|0" \
"SELECT eule.add('t_col', 'A', '{solo}') + eule.remove('t_col', 'A', '{solo}') - 1,
        (SELECT count(*) FROM eule.element e JOIN eule.collection c ON c.id = e.collection_id WHERE c.name = 't_col' AND e.element = 'solo')"
expect_error "add exige set_key" "must not be NULL" "SELECT eule.add('t_col', NULL, '{1}')"
expect_error "add exige collection" "must not be NULL" "SELECT eule.add(NULL, 'A', '{1}')"
expect_value "add sem elementos não cria conjunto vazio" "0|3" \
"SELECT eule.add('t_col', 'VAZIO', '{}'), (SELECT count(*) FROM eule.set s JOIN eule.collection c ON c.id = s.collection_id WHERE c.name = 't_col')"
expect_value "remove de conjunto inexistente" "0" "SELECT eule.remove('t_col', 'NAO_EXISTE')"
expect_value "remove em coleção inexistente" "0" "SELECT eule.remove('nao_existe', 'A')"

section "regions sempre em dia"
expect_value "7 regiões" "7" "SELECT count(*) FROM eule.regions('t_col')"
expect_ok "novo conjunto" "SELECT eule.add('t_col', 'D', '{7}')"
expect_value "regions já reflete a mudança" "C,D|{7}" \
"SELECT region_key, elements FROM eule.regions('t_col') WHERE 'D' = ANY (sets)"
expect_value "remove o conjunto inteiro" "1" "SELECT eule.remove('t_col', 'D')"
expect_value "regions volta ao anterior" "C|{7}" \
"SELECT region_key, elements FROM eule.regions('t_col') WHERE '7' = ANY (elements)"

section "views"
expect_value "membership: pares da coleção" "12" "SELECT count(*) FROM eule.membership WHERE collection = 't_col'"
expect_value "membership: conjuntos de um elemento" "A,B,C" \
"SELECT string_agg(set_key, ',' ORDER BY set_key) FROM eule.membership WHERE collection = 't_col' AND element = '3'"
expect_error "membership é somente leitura" "cannot insert|not automatically updatable|cannot be updated" \
"INSERT INTO eule.membership VALUES ('t_col', 'A', 'x')"
expect_value "collections" "t_col|3|7|12|7" \
"SELECT name, sets, elements, memberships, regions FROM eule.collections WHERE name = 't_col'"

section "load"
expect_value "carga em lote: elementos que mudaram" "7" "SELECT eule.load('t_load', \$\$
    SELECT s, e FROM (VALUES ('A',1),('A',2),('A',3),('A',4),('B',2),('B',3),('B',5),('B',6),
                             ('C',3),('C',4),('C',6),('C',7),('A',1),(NULL,9),('C',NULL)) v (s, e) \$\$)"
expect_true "mesmo diagrama que add" \
"SELECT (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_load') r) = (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_col') r)"
expect_value "load repetido não muda nada" "0" "SELECT eule.load('t_load', \$\$ SELECT 'A', 1 \$\$)"
expect_value "load acrescenta a elementos existentes" "1" "SELECT eule.load('t_load', \$\$ SELECT 'B', 1 \$\$)"
expect_value "elemento 1 agora em A e B" "1|{A,B}" "SELECT * FROM eule.locate('t_load', '{1}')"
expect_value "load com tipos não-text" "3" \
"SELECT eule.load('t_other', \$\$ SELECT i % 2 = 0, i FROM generate_series(1, 3) i \$\$)"
expect_value "duas loads na mesma transação" "2" "SELECT eule.load('t_other', 'SELECT ''x'', 10') + eule.load('t_other', 'SELECT ''y'', 11')"
expect_error "load exige query" "must not be NULL" "SELECT eule.load('t_other', NULL)"
expect_error "erro de sintaxe da consulta aparece" "syntax error" "SELECT eule.load('t_other', 'SELEC 1')"

section "drop"
expect_value "drop_collection" "t" "SELECT eule.drop_collection('t_col')"
expect_value "drop apaga conjuntos e elementos" "0|0" \
"SELECT (SELECT count(*) FROM eule.set s WHERE NOT EXISTS (SELECT 1 FROM eule.collection c WHERE c.id = s.collection_id)),
        (SELECT count(*) FROM eule.membership WHERE collection = 't_col')"
expect_value "drop de coleção inexistente" "f" "SELECT eule.drop_collection('t_col')"
expect_error "regions de coleção inexistente" 'collection "t_col" does not exist' "SELECT * FROM eule.regions('t_col')"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_load,t_other}'::text[]) c" >/dev/null
finish

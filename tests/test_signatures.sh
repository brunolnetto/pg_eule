#!/bin/bash
# Assinaturas em bigint[]: mais de 64 conjuntos, bit 63 (sinal), forma canônica,
# reaproveitamento de ids
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_wide,t_ids}'::text[]) c" >/dev/null

section "funções de assinatura"
expect_value "_sig_single em cada palavra" "{1}|{-9223372036854775808}|{0,1}|{0,0,4}" \
"SELECT eule._sig_single(0), eule._sig_single(63), eule._sig_single(64), eule._sig_single(130)"
expect_value "_sig_or estende e combina" "{1,1}|{3}|{5}" \
"SELECT eule._sig_or('{1}', '{0,1}'), eule._sig_or('{1}', '{2}'), eule._sig_or('{}', '{5}')"
expect_value "_sig_clear apara palavras zeradas" "{1}|{}|{0,0,4}" \
"SELECT eule._sig_clear('{1,1}', 64), eule._sig_clear('{1}', 0), eule._sig_clear('{0,1,4}', 64)"
expect_value "_sig_ids" "0,63,64,130" "SELECT string_agg(i::text, ',') FROM eule._sig_ids('{-9223372036854775807,1,4}') i"
expect_value "_sig_from_words com lacunas" "{1,0,4}|{1}" \
"SELECT eule._sig_from_words('{0,2}', '{1,4}'), eule._sig_from_words('{0,1}', '{1,0}')"

section "130 conjuntos (3 palavras) contra o diagrama ad hoc"
# Elemento i está nos conjuntos S000..S129 cujo índice divide i (i de 1 a 400)
PAIRS="SELECT 'S' || lpad(s::text, 3, '0'), i FROM generate_series(1, 400) i, generate_series(0, 129) s WHERE i % (s + 1) = 0"
expect_ok "load" "SELECT eule.load('t_wide', \$\$ $PAIRS \$\$)"
expect_value "130 conjuntos" "130" "SELECT sets FROM eule.collections WHERE name = 't_wide'"
expect_true "regions = diagram_of" \
"SELECT (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_wide') r) = (SELECT array_agg(r ORDER BY r) FROM eule.diagram_of(\$\$ $PAIRS \$\$) r)"
expect_value "elemento 128 = divisores de 128 até 130" "{S000,S001,S003,S007,S015,S031,S063,S127}" \
"SELECT sets FROM eule.locate('t_wide', '{128}')"
expect_value "containing com bits altos: divisores de mdc(128, 384)" "S000,S001,S003,S007,S015,S031,S063,S127" \
"SELECT string_agg(c, ',') FROM eule.containing('t_wide', '{128,384}') c"
expect_value "boundaries de um conjunto da 2ª palavra (divisores de 128, 256, 384)" \
"{S000,S001,S002,S003,S005,S007,S011,S015,S023,S031,S047,S063,S095}" \
"SELECT neighbors FROM eule.boundaries('t_wide') WHERE set_key = 'S127'"
expect_value "match: múltiplos de 129 inteiramente contidos" "S128" "SELECT eule.match('t_wide', '{129,258,387,1}')"
expect_value "remover o conjunto mais alto (id 129, 3ª palavra)" "3" "SELECT eule.remove('t_wide', 'S129')"
expect_value "elemento 130 perde a 3ª palavra (sobram ids 0..64)" "2" \
"SELECT cardinality(e.sig) FROM eule.element e JOIN eule.collection c ON c.id = e.collection_id WHERE c.name = 't_wide' AND e.element = '130'"
expect_true "todas as assinaturas canônicas e não vazias" \
"SELECT bool_and(e.sig = eule._sig_trim(e.sig) AND cardinality(e.sig) > 0) FROM eule.element e JOIN eule.collection c ON c.id = e.collection_id WHERE c.name = 't_wide'"

section "ids de conjunto"
expect_ok "três conjuntos" "SELECT eule.add('t_ids', 'a', '{1}'), eule.add('t_ids', 'b', '{1}'), eule.add('t_ids', 'c', '{1}')"
expect_value "ids na ordem de criação" "a:0 b:1 c:2" \
"SELECT string_agg(s.set_key || ':' || s.id, ' ' ORDER BY s.id) FROM eule.set s JOIN eule.collection c ON c.id = s.collection_id WHERE c.name = 't_ids'"
expect_ok "esvaziar b (remove por elementos)" "SELECT eule.remove('t_ids', 'b', '{1}')"
expect_value "conjunto vazio sai do dicionário" "a:0 c:2" \
"SELECT string_agg(s.set_key || ':' || s.id, ' ' ORDER BY s.id) FROM eule.set s JOIN eule.collection c ON c.id = s.collection_id WHERE c.name = 't_ids'"
expect_ok "novo conjunto" "SELECT eule.add('t_ids', 'd', '{2}')"
expect_value "reaproveita o menor id livre" "a:0 d:1 c:2" \
"SELECT string_agg(s.set_key || ':' || s.id, ' ' ORDER BY s.id) FROM eule.set s JOIN eule.collection c ON c.id = s.collection_id WHERE c.name = 't_ids'"
expect_value "e o bit reaproveitado não herda pertinências" "1|{a,c}
2|{d}" "SELECT * FROM eule.locate('t_ids', '{1,2}')"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_wide,t_ids}'::text[]) c" >/dev/null
finish

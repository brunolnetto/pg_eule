#!/bin/bash
# eule.generate: coleções sintéticas determinísticas
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_gen,t_gen2,t_gen3}'::text[]) c" >/dev/null

section "generate"
expect_value "carrega e devolve elementos que mudaram" "t" \
"SELECT eule.generate('t_gen', 20, 1000, 0.3) BETWEEN 990 AND 1000"
expect_value "nomes SET_0..SET_19 e ELEM_1..ELEM_1000" "20|SET_0|SET_19" \
"SELECT count(*), min(set_key), max(set_key) FILTER (WHERE set_key = 'SET_19') FROM eule.set s JOIN eule.collection c ON c.id = s.collection_id WHERE c.name = 't_gen'"
expect_true "proporção de pertinências perto de p" \
"SELECT memberships BETWEEN 0.27 * 20000 AND 0.33 * 20000 FROM eule.collections WHERE name = 't_gen'"
sql "SELECT eule.generate('t_gen2', 20, 1000, 0.3), eule.generate('t_gen3', 20, 1000, 0.3, 7)" >/dev/null
expect_value "mesma semente, mesma coleção" "t" \
"SELECT (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_gen') r) = (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_gen2') r)"
expect_value "outra semente, outra coleção" "f" \
"SELECT (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_gen') r) = (SELECT array_agg(r ORDER BY r) FROM eule.regions('t_gen3') r)"
expect_value "gerar de novo na mesma coleção não muda nada" "0" "SELECT eule.generate('t_gen', 20, 1000, 0.3)"
sql "SELECT eule.drop_collection('t_gen3')" >/dev/null
expect_value "p = 1: devolve todos os elementos" "10" "SELECT eule.generate('t_gen3', 5, 10, 1)"
expect_value "p = 1: todo elemento em todo conjunto" "5|50" "SELECT sets, memberships FROM eule.collections WHERE name = 't_gen3'"
expect_value "p = 1: uma única região com todos" "1|5" "SELECT count(*), max(cardinality(sets)) FROM eule.regions('t_gen3')"
expect_value "p = 0: nada carregado" "0" "SELECT eule.generate('t_vazia', 5, 10, 0)"
expect_value "p = 0: coleção existe, sem conjuntos" "0|0" "SELECT sets, elements FROM eule.collections WHERE name = 't_vazia'"
expect_error "sets >= 1" "sets and elements must be at least 1" "SELECT eule.generate('x', 0, 10)"
expect_error "p em [0, 1]" "p must be between 0 and 1" "SELECT eule.generate('x', 2, 10, 1.5)"

sql "SELECT eule.drop_collection(c) FROM unnest('{t_gen,t_gen2,t_gen3,t_vazia}'::text[]) c" >/dev/null
finish

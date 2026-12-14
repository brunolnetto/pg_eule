#!/bin/bash
# Consultas sobre coleções: boundaries, match, containing, locate
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection('t_q')" >/dev/null
sql "SELECT eule.add('t_q', 'A', '{1,2,3,4}'), eule.add('t_q', 'B', '{2,3,5,6}'),
            eule.add('t_q', 'C', '{3,4,6,7}'), eule.add('t_q', 'D', '{9}'),
            eule.add('t_q', 'E', '{1}')" >/dev/null

for state in stale cache; do
    [[ $state == cache ]] && sql "SELECT eule.refresh('t_q')" >/dev/null
    section "boundaries ($state)"
    expect_value "vizinhos de cada conjunto; isolado tem {}" \
"A|{B,C,E}
B|{A,C}
C|{A,B}
D|{}
E|{A}" "SELECT * FROM eule.boundaries('t_q')"
done

section "match (conjuntos contidos em items, como Euler.match)"
expect_value "subconjuntos de items" "D
E" "SELECT eule.match('t_q', '{1,9,42}')"
expect_value "A inteiro contido" "A
E" "SELECT eule.match('t_q', '{1,2,3,4}')"
expect_value "items vazio: nenhum" "" "SELECT eule.match('t_q', '{}')"

section "containing (conjuntos que contêm todos os items)"
expect_value "contêm 3 e 4" "A
C" "SELECT eule.containing('t_q', '{3,4}')"
expect_value "items repetidos não atrapalham" "A
C" "SELECT eule.containing('t_q', '{3,4,4,NULL}')"
expect_value "item ausente: nenhum" "" "SELECT eule.containing('t_q', '{3,42}')"
expect_value "items vazio: todos" "A
B
C
D
E" "SELECT eule.containing('t_q', '{}')"

section "locate"
expect_value "região de cada elemento; desconhecido tem {}" \
"3|{A,B,C}
42|{}
9|{D}" "SELECT * FROM eule.locate('t_q', '{3,9,42,3}')"

sql "SELECT eule.drop_collection('t_q')" >/dev/null
finish

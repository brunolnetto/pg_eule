#!/bin/bash
# Consultas sobre coleções: boundaries, match, containing, locate
source "$(dirname "$0")/lib.sh"

sql "SELECT eule.drop_collection('t_q')" >/dev/null
sql "SELECT eule.add('t_q', 'A', '{1,2,3,4}'), eule.add('t_q', 'B', '{2,3,5,6}'),
            eule.add('t_q', 'C', '{3,4,6,7}'), eule.add('t_q', 'D', '{9}'),
            eule.add('t_q', 'E', '{1}')" >/dev/null

section "boundaries"
expect_value "vizinhos de cada conjunto; isolado tem {}" \
"A|{B,C,E}
B|{A,C}
C|{A,B}
D|{}
E|{A}" "SELECT * FROM eule.boundaries('t_q')"

section "match (conjuntos contidos em items, como Euler.match)"
expect_value "subconjuntos de items" "D
E" "SELECT eule.match('t_q', '{1,9,42}')"
expect_value "A inteiro contido" "A
E" "SELECT eule.match('t_q', '{1,2,3,4}')"
expect_value "items vazio: nenhum" "" "SELECT eule.match('t_q', '{}')"
expect_value "NULL em items é ignorado" "D" "SELECT eule.match('t_q', '{9,NULL}')"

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

section "coleção inexistente"
for f in "boundaries('x_nao')" "match('x_nao', '{1}')" "containing('x_nao', '{1}')" "locate('x_nao', '{1}')"; do
    expect_error "$f" 'collection "x_nao" does not exist' "SELECT * FROM eule.$f"
done

sql "SELECT eule.drop_collection('t_q')" >/dev/null
finish

-- ==============================================================================
-- pg_eule — varredura de desempenho (herdada de experiments/data/euler_sql)
-- ==============================================================================
--   psql -v ON_ERROR_STOP=1 -f bench/sweep.sql
--
-- Para cada combinação (conjuntos × elementos × probabilidade de pertencer a cada
-- conjunto) carrega a coleção bench_sweep com eule.load, roda VACUUM ANALYZE e mede
-- regions, boundaries, containing e um add de um elemento. Cada medição consome a
-- saída inteira da função. Resultados em eule_bench.result. Atribuição
-- determinística (md5), então execuções são comparáveis.
-- Cuidado com a maior combinação: 40 conjuntos × 50k elementos × 0.6 = 1,2M pares.
-- ==============================================================================
\set ON_ERROR_STOP 1
SET client_min_messages = warning;
CREATE SCHEMA IF NOT EXISTS eule_bench;
DROP TABLE IF EXISTS eule_bench.result;  -- o formato mudou na 0.2
CREATE TABLE eule_bench.result (
    id             serial PRIMARY KEY,
    num_sets       int     NOT NULL,
    num_elements   int     NOT NULL,
    membership_p   numeric NOT NULL,
    memberships    bigint,
    regions        bigint,
    load_ms        numeric,
    regions_ms     numeric,
    boundaries_ms  numeric,
    containing_ms  numeric,
    add_ms         numeric,
    run_at         timestamptz DEFAULT clock_timestamp()
);

-- Carga de uma combinação (nova linha em result)
CREATE OR REPLACE PROCEDURE eule_bench.load_combo(s int, e int, p numeric)
LANGUAGE plpgsql AS $$
DECLARE t0 timestamptz;
BEGIN
    PERFORM eule.drop_collection('bench_sweep');
    t0 := clock_timestamp();
    PERFORM eule.load('bench_sweep', format($q$
        SELECT 'SET_' || sn, 'ELEM_' || en
        FROM generate_series(1, %s) en, generate_series(0, %s) sn
        WHERE ('x' || substr(md5(en || '_' || sn), 1, 8))::bit(32)::int::bigint & 1023 < %s * 1024
    $q$, e, s - 1, p));
    INSERT INTO eule_bench.result (num_sets, num_elements, membership_p, load_ms)
    VALUES (s, e, p, extract(epoch FROM clock_timestamp() - t0) * 1000);
END $$;

-- Leituras e um add sobre a coleção carregada (completa a última linha de result)
CREATE OR REPLACE PROCEDURE eule_bench.measure()
LANGUAGE plpgsql AS $$
DECLARE
    t0 timestamptz;
    r eule_bench.result%ROWTYPE;
BEGIN
    SELECT * INTO r FROM eule_bench.result ORDER BY id DESC LIMIT 1;
    SELECT c.memberships, c.regions INTO r.memberships, r.regions
    FROM eule.collections c WHERE c.name = 'bench_sweep';

    t0 := clock_timestamp();
    PERFORM sum(cardinality(x.sets) + cardinality(x.elements)) FROM eule.regions('bench_sweep') x;
    r.regions_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

    t0 := clock_timestamp();
    PERFORM sum(cardinality(x.neighbors)) FROM eule.boundaries('bench_sweep') x;
    r.boundaries_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

    t0 := clock_timestamp();
    PERFORM count(*) FROM eule.containing('bench_sweep', '{ELEM_1,ELEM_2}');
    r.containing_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

    t0 := clock_timestamp();
    PERFORM eule.add('bench_sweep', 'SET_0', '{novo}');
    r.add_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

    UPDATE eule_bench.result SET memberships = r.memberships, regions = r.regions,
        regions_ms = r.regions_ms, boundaries_ms = r.boundaries_ms,
        containing_ms = r.containing_ms, add_ms = r.add_ms
    WHERE id = r.id;
END $$;

-- Uma combinação por vez: carga, VACUUM ANALYZE (fora de transação), medições
SELECT format('CALL eule_bench.load_combo(%s, %s, %s)', s, e, p),
       'VACUUM ANALYZE eule.element',
       'CALL eule_bench.measure()'
FROM unnest(ARRAY[5, 10, 20, 40]) s,
     unnest(ARRAY[1000, 10000, 50000]) e,
     unnest(ARRAY[0.10, 0.30, 0.60]) p
ORDER BY s, e, p
\gexec

SELECT eule.drop_collection('bench_sweep');
DROP PROCEDURE eule_bench.load_combo(int, int, numeric);
DROP PROCEDURE eule_bench.measure();

SELECT num_sets, num_elements, membership_p, memberships, regions,
       round(load_ms, 1) AS load_ms, round(regions_ms, 1) AS regions_ms,
       round(boundaries_ms, 1) AS boundaries_ms, round(containing_ms, 1) AS containing_ms,
       round(add_ms, 1) AS add_ms
FROM eule_bench.result
ORDER BY num_sets, num_elements, membership_p;

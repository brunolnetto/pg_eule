-- ==============================================================================
-- pg_eule — varredura de desempenho (herdada de experiments/data/euler_sql)
-- ==============================================================================
--   psql -v ON_ERROR_STOP=1 -f bench/sweep.sql
--
-- Para cada combinação (conjuntos × elementos × probabilidade de pertencer a cada
-- conjunto) carrega a coleção bench_sweep e mede: carga, cálculo ao vivo (coleção
-- stale), refresh e leitura do cache. Resultados em eule_bench.result.
-- Atribuição determinística (md5), então execuções são comparáveis.
-- Cuidado com a maior combinação: 40 conjuntos × 50k elementos × 0.6 = 1,2M linhas.
-- ==============================================================================
\set ON_ERROR_STOP 1
CREATE SCHEMA IF NOT EXISTS eule_bench;
CREATE TABLE IF NOT EXISTS eule_bench.result (
    id             serial PRIMARY KEY,
    num_sets       int     NOT NULL,
    num_elements   int     NOT NULL,
    membership_p   numeric NOT NULL,
    memberships    bigint,
    regions        bigint,
    load_ms        numeric,
    live_ms        numeric,
    refresh_ms     numeric,
    cached_ms      numeric,
    run_at         timestamptz DEFAULT clock_timestamp()
);

DO $bench$
DECLARE
    set_counts  int[]     := ARRAY[5, 10, 20, 40];
    elem_counts int[]     := ARRAY[1000, 10000, 50000];
    probs       numeric[] := ARRAY[0.10, 0.30, 0.60];
    s int; e int; p numeric;
    t0 timestamptz;
    r eule_bench.result%ROWTYPE;
BEGIN
    FOREACH s IN ARRAY set_counts LOOP
    FOREACH e IN ARRAY elem_counts LOOP
    FOREACH p IN ARRAY probs LOOP
        PERFORM eule.drop_collection('bench_sweep');
        r := NULL; r.num_sets := s; r.num_elements := e; r.membership_p := p;

        t0 := clock_timestamp();
        INSERT INTO eule.membership (collection, set_key, element)
        SELECT 'bench_sweep', 'SET_' || sn, 'ELEM_' || en
        FROM generate_series(1, e) en, generate_series(0, s - 1) sn
        WHERE ('x' || substr(md5(en || '_' || sn), 1, 8))::bit(32)::int::bigint & 1023 < p * 1024;
        GET DIAGNOSTICS r.memberships = ROW_COUNT;
        r.load_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

        t0 := clock_timestamp();
        PERFORM count(*) FROM eule.regions('bench_sweep');           -- stale: ao vivo
        r.live_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

        t0 := clock_timestamp();
        r.regions := eule.refresh('bench_sweep');
        r.refresh_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

        t0 := clock_timestamp();
        PERFORM count(*) FROM eule.regions('bench_sweep');           -- em dia: cache
        r.cached_ms := extract(epoch FROM clock_timestamp() - t0) * 1000;

        INSERT INTO eule_bench.result (num_sets, num_elements, membership_p, memberships,
                                       regions, load_ms, live_ms, refresh_ms, cached_ms)
        VALUES (r.num_sets, r.num_elements, r.membership_p, r.memberships,
                r.regions, r.load_ms, r.live_ms, r.refresh_ms, r.cached_ms);
        RAISE NOTICE 'sets=% elems=% p=% → % linhas, % regiões, ao vivo % ms, cache % ms',
            s, e, p, r.memberships, r.regions, round(r.live_ms, 1), round(r.cached_ms, 1);
    END LOOP; END LOOP; END LOOP;
    PERFORM eule.drop_collection('bench_sweep');
END
$bench$;

SELECT num_sets, num_elements, membership_p, memberships, regions,
       round(load_ms, 1) AS load_ms, round(live_ms, 1) AS live_ms,
       round(refresh_ms, 1) AS refresh_ms, round(cached_ms, 1) AS cached_ms
FROM eule_bench.result
WHERE run_at >= (SELECT max(run_at) - interval '1 hour' FROM eule_bench.result)
ORDER BY num_sets, num_elements, membership_p;

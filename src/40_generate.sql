-- ==============================================================================
-- pg_eule — coleções sintéticas (demonstração, testes, benchmark)
-- ==============================================================================

-- generate: carrega na coleção `sets` conjuntos (SET_0 … SET_{sets-1}) sobre
-- `elements` elementos (ELEM_1 … ELEM_{elements}); cada elemento está em cada
-- conjunto com probabilidade p. Determinística: a mesma semente gera sempre a
-- mesma coleção (hash do par, não random()). Devolve quantos elementos mudaram,
-- como eule.load.
CREATE OR REPLACE FUNCTION eule.generate(
    collection text,
    sets       int,
    elements   int,
    p          float8 DEFAULT 0.3,
    seed       bigint DEFAULT 0
) RETURNS bigint LANGUAGE plpgsql AS $$
BEGIN
    IF sets IS NULL OR sets < 1 OR elements IS NULL OR elements < 1 THEN
        RAISE EXCEPTION 'eule.generate: sets and elements must be at least 1';
    END IF;
    IF p IS NULL OR p < 0 OR p > 1 THEN
        RAISE EXCEPTION 'eule.generate: p must be between 0 and 1';
    END IF;
    RETURN eule.load(collection, format($q$
        SELECT 'SET_' || sn, 'ELEM_' || en
        FROM generate_series(1, %s) en, generate_series(0, %s) sn
        WHERE (hashtextextended(en || '_' || sn, %s) & 4294967295)::float8 < %s * 4294967296
    $q$, elements, sets - 1, coalesce(seed, 0), p));
END $$;
COMMENT ON FUNCTION eule.generate(text, int, int, float8, bigint) IS
    'Load a synthetic collection: each of `elements` elements is in each of `sets` sets with probability p (deterministic per seed)';

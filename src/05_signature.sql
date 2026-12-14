-- ==============================================================================
-- pg_eule — assinaturas (bitmask de conjuntos em bigint[])
-- ==============================================================================
-- Formato canônico, para que assinaturas iguais sejam arrays iguais (GROUP BY sig):
--   * a palavra i (índice 1) guarda os bits dos ids 64*(i-1) .. 64*i-1;
--   * o id k é o bit (k % 64) da palavra k / 64 + 1;
--   * sem palavras zeradas no fim; a assinatura vazia é '{}'.
-- Com até 64 conjuntos toda assinatura tem uma palavra só: as funções usadas por
-- linha têm um caminho rápido para esse caso, escrito como CASE de uma expressão
-- simples para que o planejador possa embutir a função na consulta.
-- ==============================================================================

-- O conjunto `id` está na assinatura?
CREATE OR REPLACE FUNCTION eule._sig_has(sig bigint[], id int)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT coalesce(sig[id / 64 + 1], 0) & (1::bigint << (id % 64)) <> 0
$$;

-- Assinatura com um conjunto só
CREATE OR REPLACE FUNCTION eule._sig_single(id int)
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT array_fill(0::bigint, ARRAY[id / 64]) || (1::bigint << (id % 64))
$$;

-- Remove palavras zeradas do fim
CREATE OR REPLACE FUNCTION eule._sig_trim(sig bigint[])
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT coalesce(
        sig[1:(SELECT max(i) FROM generate_subscripts(sig, 1) i WHERE sig[i] <> 0)],
        '{}')
$$;

-- Assinatura a partir de pares (palavra a partir de 0, bits), palavras distintas
CREATE OR REPLACE FUNCTION eule._sig_from_words(words int[], bits bigint[])
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT eule._sig_trim(array_agg(coalesce(u.b, 0) ORDER BY g))
    FROM generate_series(0, (SELECT max(w) FROM unnest(words) w)) g
    LEFT JOIN unnest(words, bits) AS u (w, b) ON u.w = g
$$;

-- União (OR) de duas assinaturas
CREATE OR REPLACE FUNCTION eule._sig_or_n(a bigint[], b bigint[])
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT coalesce(array_agg(coalesce(a[i], 0) | coalesce(b[i], 0) ORDER BY i), '{}')
    FROM generate_series(1, greatest(cardinality(a), cardinality(b))) i
$$;
CREATE OR REPLACE FUNCTION eule._sig_or(a bigint[], b bigint[])
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN cardinality(a) = 0 THEN b
        WHEN cardinality(b) = 0 THEN a
        WHEN cardinality(a) = 1 AND cardinality(b) = 1 THEN ARRAY[a[1] | b[1]]
        ELSE eule._sig_or_n(a, b)
    END
$$;

-- Tira o conjunto `id` da assinatura
CREATE OR REPLACE FUNCTION eule._sig_clear_n(sig bigint[], id int)
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT eule._sig_trim(array_agg(
        CASE WHEN i = id / 64 + 1 THEN sig[i] & ~(1::bigint << (id % 64)) ELSE sig[i] END
        ORDER BY i))
    FROM generate_subscripts(sig, 1) i
$$;
CREATE OR REPLACE FUNCTION eule._sig_clear(sig bigint[], id int)
RETURNS bigint[] LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT CASE
        WHEN cardinality(sig) = 1 AND id < 64 THEN
            CASE WHEN sig[1] & ~(1::bigint << id) = 0 THEN '{}'::bigint[]
                 ELSE ARRAY[sig[1] & ~(1::bigint << id)] END
        ELSE eule._sig_clear_n(sig, id)
    END
$$;

-- Ids dos conjuntos presentes na assinatura
CREATE OR REPLACE FUNCTION eule._sig_ids(sig bigint[])
RETURNS SETOF int LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT (i - 1) * 64 + b
    FROM generate_subscripts(sig, 1) i, generate_series(0, 63) b
    WHERE sig[i] & (1::bigint << b) <> 0
    ORDER BY 1
$$;

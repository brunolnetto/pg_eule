-- ==============================================================================
-- pg_eule — consultas sobre coleções
-- ==============================================================================

CREATE OR REPLACE FUNCTION eule._collection_id(collection text)
RETURNS bigint LANGUAGE plpgsql STABLE AS $$
DECLARE
    cid bigint;
BEGIN
    SELECT c.id INTO cid FROM eule.collection c WHERE c.name = _collection_id.collection;
    IF cid IS NULL THEN
        RAISE EXCEPTION 'eule: collection "%" does not exist', collection
            USING HINT = 'Create it with eule.add(...) or eule.load(...). '
                         'For ad hoc sets use eule.diagram(jsonb) or eule.diagram_of(query).';
    END IF;
    RETURN cid;
END $$;

-- regions: o diagrama da coleção, calculado das assinaturas (sempre em dia).
CREATE OR REPLACE FUNCTION eule.regions(collection text)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    cid bigint := eule._collection_id(regions.collection);
BEGIN
    RETURN QUERY SELECT * FROM eule._regions(format($q$
        sigs AS (SELECT element, sig FROM eule.element WHERE collection_id = %1$s),
        dict AS MATERIALIZED (SELECT id, set_key FROM eule.set WHERE collection_id = %1$s)
    $q$, cid));
END $$;
COMMENT ON FUNCTION eule.regions(text) IS 'Euler regions of a collection';

-- boundaries: vizinhos de cada conjunto = OR das assinaturas das regiões que o
-- contêm. Em vez de testar cada conjunto contra cada região, as regiões são
-- agrupadas por (palavra, byte, valor do byte) — no máximo 8 × 255 grupos por
-- palavra — e só os grupos se expandem nos conjuntos dos bits daquele byte.
-- Uma coluna por palavra de 64 bits, então a consulta é montada sob medida.
-- Conjuntos sem vizinhos aparecem com array vazio, como em
-- eule.Euler.euler_boundaries() da lib Python.
CREATE OR REPLACE FUNCTION eule.boundaries(collection text)
RETURNS TABLE (set_key text, neighbors text[])
LANGUAGE plpgsql STABLE AS $$
DECLARE
    cid bigint := eule._collection_id(collection);
    nw  int;
BEGIN
    SELECT coalesce(max(s.id) / 64 + 1, 1) INTO nw FROM eule.set s WHERE s.collection_id = cid;
    RETURN QUERY EXECUTE format($q$
        WITH d AS MATERIALIZED (SELECT s.id, s.set_key FROM eule.set s WHERE s.collection_id = $1),
        r AS MATERIALIZED (SELECT DISTINCT e.sig FROM eule.element e WHERE e.collection_id = $1),
        lut AS MATERIALIZED (
            SELECT v, p FROM generate_series(1, 255) v, generate_series(0, 7) p WHERE v & (1 << p) <> 0
        ),
        g AS (
            SELECT w, b, (r.sig[w] >> (8 * b)) & 255 AS v, %1$s
            FROM r, generate_series(1, %2$s) w, generate_series(0, 7) b
            GROUP BY 1, 2, 3
        ),
        nb AS (
            SELECT (g.w - 1) * 64 + 8 * g.b + lut.p AS id, %3$s
            FROM g JOIN lut ON lut.v = g.v GROUP BY 1
        ),
        pairs AS (
            SELECT nb.id, (w - 1) * 64 + 8 * b + lut.p AS o
            FROM nb, generate_series(1, %2$s) w, generate_series(0, 7) b, lut
            WHERE lut.v = ((ARRAY[%4$s])[w] >> (8 * b)) & 255
        )
        SELECT d.set_key, coalesce(x.nbrs, '{}')
        FROM d LEFT JOIN (
            SELECT pairs.id, array_agg(o.set_key ORDER BY o.set_key) AS nbrs
            FROM pairs JOIN d o ON o.id = pairs.o
            WHERE pairs.o <> pairs.id
            GROUP BY pairs.id
        ) x ON x.id = d.id
        ORDER BY d.set_key
    $q$,
        (SELECT string_agg(format('bit_or(coalesce(r.sig[%s], 0)) AS w%s', w, w), ', ' ORDER BY w) FROM generate_series(1, nw) w),
        nw,
        (SELECT string_agg(format('bit_or(g.w%s) AS w%s', w, w), ', ' ORDER BY w) FROM generate_series(1, nw) w),
        (SELECT string_agg(format('nb.w%s', w), ', ' ORDER BY w) FROM generate_series(1, nw) w)
    ) USING cid;
END $$;
COMMENT ON FUNCTION eule.boundaries(text) IS 'Neighbouring sets of each set (sets sharing a region)';

-- match: conjuntos inteiramente contidos em items (semântica de Euler.match()):
-- os que não aparecem em nenhum elemento fora de items.
CREATE OR REPLACE FUNCTION eule.match(collection text, items text[])
RETURNS SETOF text LANGUAGE sql STABLE AS $$
    WITH c AS (SELECT eule._collection_id(match.collection) AS id),
    inside AS (SELECT DISTINCT i FROM unnest(match.items) i WHERE i IS NOT NULL),
    outside AS (  -- anti-join (hash), não uma busca no array por elemento
        SELECT w.i, bit_or(w.bits) AS bits
        FROM eule.element e, c, unnest(e.sig) WITH ORDINALITY AS w (bits, i)
        WHERE e.collection_id = c.id
          AND NOT EXISTS (SELECT 1 FROM inside WHERE inside.i = e.element)
        GROUP BY w.i
    )
    SELECT s.set_key
    FROM eule.set s, c
    WHERE s.collection_id = c.id
      AND NOT EXISTS (SELECT 1 FROM outside o
                      WHERE o.i = s.id / 64 + 1 AND o.bits & (1::bigint << (s.id % 64)) <> 0)
    ORDER BY s.set_key
$$;
COMMENT ON FUNCTION eule.match(text, text[]) IS 'Sets whose elements are all in items (subset of items)';

-- containing: conjuntos que contêm todos os items (items vazio: todos os conjuntos):
-- o AND das assinaturas dos items, se todos existirem.
CREATE OR REPLACE FUNCTION eule.containing(collection text, items text[])
RETURNS SETOF text LANGUAGE sql STABLE AS $$
    WITH c AS (SELECT eule._collection_id(containing.collection) AS id),
    want AS (SELECT DISTINCT i FROM unnest(containing.items) i WHERE i IS NOT NULL),
    hit AS (
        SELECT e.sig FROM eule.element e, c
        WHERE e.collection_id = c.id AND e.element IN (SELECT i FROM want)
    ),
    common AS (
        SELECT g.i, bit_and(coalesce(h.sig[g.i], 0)) AS bits
        FROM hit h, generate_series(1, (SELECT max(cardinality(sig)) FROM hit)) g (i)
        GROUP BY g.i
    )
    SELECT s.set_key
    FROM eule.set s, c
    WHERE s.collection_id = c.id
      AND (NOT EXISTS (SELECT 1 FROM want)
           OR ((SELECT count(*) FROM hit) = (SELECT count(*) FROM want)
               AND EXISTS (SELECT 1 FROM common m
                           WHERE m.i = s.id / 64 + 1 AND m.bits & (1::bigint << (s.id % 64)) <> 0)))
    ORDER BY s.set_key
$$;
COMMENT ON FUNCTION eule.containing(text, text[]) IS 'Sets that contain every one of items (superset of items)';

-- locate: em quais conjuntos (= em qual região) está cada elemento.
CREATE OR REPLACE FUNCTION eule.locate(collection text, elements text[])
RETURNS TABLE (element text, sets text[])
LANGUAGE sql STABLE AS $$
    WITH c AS (SELECT eule._collection_id(locate.collection) AS id)
    SELECT x.element,
           coalesce((SELECT array_agg(s.set_key ORDER BY s.set_key)
                     FROM eule.set s
                     WHERE s.collection_id = c.id AND eule._sig_has(e.sig, s.id)), '{}')
    FROM c
    CROSS JOIN (SELECT DISTINCT x AS element FROM unnest(locate.elements) x WHERE x IS NOT NULL) x
    LEFT JOIN eule.element e ON e.collection_id = c.id AND e.element = x.element
    ORDER BY x.element
$$;
COMMENT ON FUNCTION eule.locate(text, text[]) IS 'The sets (i.e. the region) each element belongs to; {} if none';

-- Pertinências como pares (somente leitura; escreva com add/remove/load)
CREATE OR REPLACE VIEW eule.membership AS
SELECT c.name AS collection, s.set_key, e.element
FROM eule.element e
JOIN eule.collection c ON c.id = e.collection_id
JOIN eule.set s ON s.collection_id = e.collection_id AND eule._sig_has(e.sig, s.id);
COMMENT ON VIEW eule.membership IS 'Set memberships as (collection, set_key, element) rows; read-only';

-- Visão geral das coleções
CREATE OR REPLACE VIEW eule.collections AS
SELECT c.name,
       (SELECT count(*) FROM eule.set s WHERE s.collection_id = c.id) AS sets,
       (SELECT count(*) FROM eule.element e WHERE e.collection_id = c.id) AS elements,
       (SELECT coalesce(sum(bit_count(w::bit(64))), 0)
        FROM eule.element e, unnest(e.sig) w WHERE e.collection_id = c.id) AS memberships,
       (SELECT count(DISTINCT e.sig) FROM eule.element e WHERE e.collection_id = c.id) AS regions,
       c.created_at, c.changed_at
FROM eule.collection c;
COMMENT ON VIEW eule.collections IS 'Collections with their number of sets, elements, memberships and regions';

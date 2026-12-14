-- ==============================================================================
-- pg_eule — consultas sobre coleções
-- ==============================================================================

-- regions: o diagrama da coleção. Lê o cache quando está em dia; se a coleção está
-- stale, calcula na hora — o resultado é sempre correto, refresh só acelera.
CREATE OR REPLACE FUNCTION eule.regions(collection text)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    is_stale boolean;
BEGIN
    SELECT c.stale INTO is_stale FROM eule.collection c WHERE c.name = regions.collection;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'eule: collection "%" does not exist', regions.collection
            USING HINT = 'For ad hoc sets use eule.diagram(jsonb) or eule.diagram_of(query).';
    END IF;
    IF is_stale THEN
        RETURN QUERY SELECT * FROM eule._live_regions(regions.collection);
    ELSE
        RETURN QUERY
        SELECT array_to_string(r.sets, ','), r.sets, r.elements, r.element_count
        FROM eule.region r
        WHERE r.collection = regions.collection
        ORDER BY cardinality(r.sets) DESC, r.sets;
    END IF;
END $$;
COMMENT ON FUNCTION eule.regions(text) IS
    'Euler regions of a collection (cached when fresh, computed live when stale)';

-- boundaries: para cada conjunto, os conjuntos com que ele divide alguma região
-- (vizinhos no diagrama). Conjuntos sem vizinhos aparecem com array vazio, como em
-- eule.Euler.euler_boundaries() da lib Python.
CREATE OR REPLACE FUNCTION eule.boundaries(collection text)
RETURNS TABLE (set_key text, neighbors text[])
LANGUAGE sql STABLE AS $$
    WITH r AS (SELECT sets FROM eule.regions(boundaries.collection)),
    k AS (SELECT DISTINCT unnest(r.sets) AS set_key FROM r)
    SELECT k.set_key,
           coalesce(array_agg(DISTINCT x.n ORDER BY x.n) FILTER (WHERE x.n IS NOT NULL), '{}')
    FROM k
    LEFT JOIN LATERAL (
        SELECT unnest(r.sets) AS n FROM r WHERE k.set_key = ANY (r.sets)
    ) x ON x.n <> k.set_key
    GROUP BY k.set_key
    ORDER BY k.set_key
$$;
COMMENT ON FUNCTION eule.boundaries(text) IS 'Neighbouring sets of each set (sets sharing a region)';

-- match: conjuntos inteiramente contidos em items (semântica de Euler.match()).
CREATE OR REPLACE FUNCTION eule.match(collection text, items text[])
RETURNS SETOF text LANGUAGE sql STABLE AS $$
    SELECT m.set_key
    FROM eule.membership m
    WHERE m.collection = match.collection
    GROUP BY m.set_key
    HAVING bool_and(m.element = ANY (match.items))
    ORDER BY m.set_key
$$;
COMMENT ON FUNCTION eule.match(text, text[]) IS 'Sets whose elements are all in items (subset of items)';

-- containing: conjuntos que contêm todos os items (items vazio: todos os conjuntos).
CREATE OR REPLACE FUNCTION eule.containing(collection text, items text[])
RETURNS SETOF text LANGUAGE sql STABLE AS $$
    WITH want AS (SELECT DISTINCT i FROM unnest(containing.items) i WHERE i IS NOT NULL)
    SELECT m.set_key
    FROM eule.membership m
    WHERE m.collection = containing.collection
      AND (m.element IN (SELECT i FROM want) OR NOT EXISTS (SELECT 1 FROM want))
    GROUP BY m.set_key
    HAVING count(DISTINCT m.element) FILTER (WHERE m.element IN (SELECT i FROM want))
           = (SELECT count(*) FROM want)
    ORDER BY m.set_key
$$;
COMMENT ON FUNCTION eule.containing(text, text[]) IS 'Sets that contain every one of items (superset of items)';

-- locate: em quais conjuntos (= em qual região) está cada elemento.
CREATE OR REPLACE FUNCTION eule.locate(collection text, elements text[])
RETURNS TABLE (element text, sets text[])
LANGUAGE sql STABLE AS $$
    SELECT e.element,
           coalesce(array_agg(m.set_key ORDER BY m.set_key) FILTER (WHERE m.set_key IS NOT NULL), '{}')
    FROM (SELECT DISTINCT x AS element FROM unnest(locate.elements) x WHERE x IS NOT NULL) e
    LEFT JOIN eule.membership m
           ON m.collection = locate.collection AND m.element = e.element
    GROUP BY e.element
    ORDER BY e.element
$$;
COMMENT ON FUNCTION eule.locate(text, text[]) IS 'The sets (i.e. the region) each element belongs to; {} if none';

-- Visão geral das coleções
CREATE OR REPLACE VIEW eule.collections AS
SELECT c.name,
       (SELECT count(DISTINCT m.set_key) FROM eule.membership m WHERE m.collection = c.name) AS sets,
       (SELECT count(DISTINCT m.element) FROM eule.membership m WHERE m.collection = c.name) AS elements,
       (SELECT count(*)                  FROM eule.membership m WHERE m.collection = c.name) AS memberships,
       CASE WHEN c.stale THEN NULL
            ELSE (SELECT count(*) FROM eule.region r WHERE r.collection = c.name) END AS cached_regions,
       c.stale, c.created_at, c.changed_at, c.refreshed_at
FROM eule.collection c;
COMMENT ON VIEW eule.collections IS 'Collections with sizes and cache state (cached_regions NULL while stale)';

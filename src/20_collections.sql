-- ==============================================================================
-- pg_eule — coleções: escrita e cache
-- ==============================================================================

-- add: insere elementos num conjunto (cria a coleção se preciso). Devolve quantos
-- pares eram novos.
CREATE OR REPLACE FUNCTION eule.add(collection text, set_key text, elements text[])
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    n bigint;
BEGIN
    IF add.collection IS NULL OR add.set_key IS NULL THEN
        RAISE EXCEPTION 'eule.add: collection and set_key must not be NULL';
    END IF;
    INSERT INTO eule.membership (collection, set_key, element)
    SELECT add.collection, add.set_key, e
    FROM unnest(add.elements) e WHERE e IS NOT NULL
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;
COMMENT ON FUNCTION eule.add(text, text, text[]) IS 'Add elements to a set; returns how many were new';

-- remove: tira elementos de um conjunto; elements NULL remove o conjunto inteiro.
CREATE OR REPLACE FUNCTION eule.remove(collection text, set_key text, elements text[] DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    n bigint;
BEGIN
    DELETE FROM eule.membership m
    WHERE m.collection = remove.collection
      AND m.set_key = remove.set_key
      AND (remove.elements IS NULL OR m.element = ANY (remove.elements));
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;
COMMENT ON FUNCTION eule.remove(text, text, text[]) IS
    'Remove elements from a set (all of them when elements is NULL); returns how many were removed';

CREATE OR REPLACE FUNCTION eule.drop_collection(collection text)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM eule.membership m WHERE m.collection = drop_collection.collection;
    DELETE FROM eule.collection c WHERE c.name = drop_collection.collection;  -- cascata: region
    RETURN FOUND;
END $$;
COMMENT ON FUNCTION eule.drop_collection(text) IS 'Delete a collection, its memberships and its cache';

-- refresh: recalcula o cache de regiões. Trava a linha da coleção antes de ler:
-- uma escrita concorrente em membership também atualiza essa linha (trigger), então
-- ou ela terminou antes (e o cálculo a enxerga) ou espera e deixa a coleção stale.
CREATE OR REPLACE FUNCTION eule.refresh(collection text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    n bigint;
BEGIN
    PERFORM 1 FROM eule.collection c WHERE c.name = refresh.collection FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'eule: collection "%" does not exist', refresh.collection
            USING HINT = 'Create it with eule.add(collection, set_key, elements).';
    END IF;
    DELETE FROM eule.region r WHERE r.collection = refresh.collection;
    INSERT INTO eule.region (collection, sets, elements, element_count)
    SELECT refresh.collection, d.sets, d.elements, d.element_count
    FROM eule._live_regions(refresh.collection) d;
    GET DIAGNOSTICS n = ROW_COUNT;
    UPDATE eule.collection c SET stale = false, refreshed_at = now()
    WHERE c.name = refresh.collection;
    RETURN n;
END $$;
COMMENT ON FUNCTION eule.refresh(text) IS 'Rebuild the region cache of a collection; returns the number of regions';

CREATE OR REPLACE FUNCTION eule.refresh_all(only_stale boolean DEFAULT true)
RETURNS TABLE (collection text, regions bigint) LANGUAGE plpgsql AS $$
DECLARE
    c text;
BEGIN
    FOR c IN SELECT name FROM eule.collection
             WHERE NOT only_stale OR stale ORDER BY name LOOP
        collection := c;
        regions := eule.refresh(c);
        RETURN NEXT;
    END LOOP;
END $$;
COMMENT ON FUNCTION eule.refresh_all(boolean) IS 'Refresh every (stale) collection';

-- Diagrama calculado na hora a partir de membership (uso interno)
CREATE OR REPLACE FUNCTION eule._live_regions(collection text)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE sql STABLE AS $$
    WITH by_element AS (
        SELECT m.element, array_agg(m.set_key ORDER BY m.set_key) AS sets
        FROM eule.membership m
        WHERE m.collection = _live_regions.collection
        GROUP BY m.element
    )
    SELECT array_to_string(b.sets, ','), b.sets,
           array_agg(b.element ORDER BY b.element), count(*)
    FROM by_element b
    GROUP BY b.sets
    ORDER BY cardinality(b.sets) DESC, b.sets
$$;

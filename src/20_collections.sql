-- ==============================================================================
-- pg_eule — coleções: escrita
-- ==============================================================================
-- Toda escrita trava a linha da coleção (FOR UPDATE): escritas na mesma coleção são
-- serializadas (alocação de ids de conjunto e atualização de assinaturas), e
-- coleções diferentes não se bloqueiam.
-- ==============================================================================

-- Id da coleção para escrita: cria se preciso, trava e marca changed_at.
CREATE OR REPLACE FUNCTION eule._lock_collection(collection text, create_missing boolean)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    cid bigint;
BEGIN
    IF collection IS NULL THEN
        RAISE EXCEPTION 'eule: collection must not be NULL';
    END IF;
    IF create_missing THEN
        INSERT INTO eule.collection (name) VALUES (collection) ON CONFLICT (name) DO NOTHING;
    END IF;
    UPDATE eule.collection c SET changed_at = now()
    WHERE c.name = _lock_collection.collection
    RETURNING c.id INTO cid;  -- o UPDATE já trava a linha
    RETURN cid;
END $$;

-- Ids para os conjuntos que ainda não existem na coleção (os menores ids livres,
-- na ordem das chaves). Chamada com a coleção travada.
CREATE OR REPLACE FUNCTION eule._ensure_sets(cid bigint, keys text[])
RETURNS void LANGUAGE sql AS $$
    WITH new AS (
        SELECT k AS set_key, row_number() OVER (ORDER BY k) AS rn
        FROM (SELECT DISTINCT k FROM unnest(keys) k WHERE k IS NOT NULL) u
        WHERE NOT EXISTS (SELECT 1 FROM eule.set s WHERE s.collection_id = cid AND s.set_key = u.k)
    ), free AS (
        SELECT g AS id, row_number() OVER (ORDER BY g) AS rn
        FROM generate_series(0, (SELECT count(*) FROM eule.set s WHERE s.collection_id = cid)
                                + (SELECT count(*) FROM new) - 1) g
        WHERE NOT EXISTS (SELECT 1 FROM eule.set s WHERE s.collection_id = cid AND s.id = g)
    )
    INSERT INTO eule.set (collection_id, id, set_key)
    SELECT cid, f.id, n.set_key FROM new n JOIN free f USING (rn)
$$;

-- Apaga do dicionário os conjuntos que ficaram sem elementos.
CREATE OR REPLACE FUNCTION eule._drop_empty_sets(cid bigint, ids int[])
RETURNS void LANGUAGE sql AS $$
    DELETE FROM eule.set s
    WHERE s.collection_id = cid AND s.id = ANY (ids)
      AND NOT EXISTS (SELECT 1 FROM eule.element e
                      WHERE e.collection_id = cid AND eule._sig_has(e.sig, s.id))
$$;

-- load: carga em lote a partir de qualquer consulta cujas duas primeiras colunas são
-- (conjunto, elemento). Acrescenta às pertinências existentes. A consulta roda uma
-- vez, com os privilégios de quem chama. Devolve quantos elementos mudaram.
CREATE OR REPLACE FUNCTION eule.load(collection text, query text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    cid bigint := eule._lock_collection(load.collection, true);
    n bigint;
BEGIN
    IF query IS NULL THEN
        RAISE EXCEPTION 'eule.load: query must not be NULL';
    END IF;
    CREATE TEMP TABLE IF NOT EXISTS _eule_load (set_key text, element text) ON COMMIT DELETE ROWS;
    TRUNCATE _eule_load;
    EXECUTE format($q$
        INSERT INTO _eule_load
        SELECT q.s::text, q.e::text FROM (%s) AS q (s, e)
        WHERE q.s IS NOT NULL AND q.e IS NOT NULL
    $q$, query);
    ANALYZE _eule_load;
    PERFORM eule._ensure_sets(cid, ARRAY(SELECT DISTINCT set_key FROM _eule_load));
    EXECUTE format($q$
        INSERT INTO eule.element AS e (collection_id, element, sig)
        SELECT $1, n.element, n.sig FROM (%s) n
        ON CONFLICT (collection_id, element) DO UPDATE
            SET sig = eule._sig_or(e.sig, excluded.sig)
            WHERE eule._sig_or(e.sig, excluded.sig) IS DISTINCT FROM e.sig
    $q$, eule._sigs_sql(format(
        'SELECT l.element, s.id FROM _eule_load l JOIN eule.set s ON s.collection_id = %s AND s.set_key = l.set_key',
        cid)))
    USING cid;
    GET DIAGNOSTICS n = ROW_COUNT;
    TRUNCATE _eule_load;
    RETURN n;
END $$;
COMMENT ON FUNCTION eule.load(text, text) IS
    'Bulk-load (set_key, element) pairs from any query into a collection; returns how many elements changed';

-- add: insere elementos num conjunto (cria a coleção e o conjunto se preciso).
-- Devolve quantas pertinências eram novas.
CREATE OR REPLACE FUNCTION eule.add(collection text, set_key text, elements text[])
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    cid bigint;
    sid int;
    n bigint;
BEGIN
    IF add.set_key IS NULL THEN
        RAISE EXCEPTION 'eule.add: collection and set_key must not be NULL';
    END IF;
    cid := eule._lock_collection(add.collection, true);
    PERFORM eule._ensure_sets(cid, ARRAY[add.set_key]);
    SELECT s.id INTO sid FROM eule.set s WHERE s.collection_id = cid AND s.set_key = add.set_key;

    INSERT INTO eule.element AS e (collection_id, element, sig)
    SELECT cid, x, eule._sig_single(sid)
    FROM (SELECT DISTINCT x FROM unnest(add.elements) x WHERE x IS NOT NULL) u
    ON CONFLICT (collection_id, element) DO UPDATE
        SET sig = eule._sig_or(e.sig, excluded.sig)
        WHERE NOT eule._sig_has(e.sig, sid);
    GET DIAGNOSTICS n = ROW_COUNT;

    IF n = 0 THEN  -- nada inserido: um conjunto novo ficaria vazio
        PERFORM eule._drop_empty_sets(cid, ARRAY[sid]);
    END IF;
    RETURN n;
END $$;
COMMENT ON FUNCTION eule.add(text, text, text[]) IS 'Add elements to a set; returns how many were new';

-- remove: tira elementos de um conjunto; elements NULL remove o conjunto inteiro.
-- Devolve quantas pertinências foram removidas.
CREATE OR REPLACE FUNCTION eule.remove(collection text, set_key text, elements text[] DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    cid bigint := eule._lock_collection(remove.collection, false);
    sid int;
    n1 bigint;
    n2 bigint;
BEGIN
    SELECT s.id INTO sid FROM eule.set s WHERE s.collection_id = cid AND s.set_key = remove.set_key;
    IF sid IS NULL THEN
        RETURN 0;
    END IF;
    -- Elementos que só estavam neste conjunto saem; os demais perdem o bit
    DELETE FROM eule.element e
    WHERE e.collection_id = cid
      AND (remove.elements IS NULL OR e.element = ANY (remove.elements))
      AND e.sig = eule._sig_single(sid);
    GET DIAGNOSTICS n1 = ROW_COUNT;
    UPDATE eule.element e SET sig = eule._sig_clear(e.sig, sid)
    WHERE e.collection_id = cid
      AND (remove.elements IS NULL OR e.element = ANY (remove.elements))
      AND eule._sig_has(e.sig, sid);
    GET DIAGNOSTICS n2 = ROW_COUNT;

    IF remove.elements IS NULL THEN
        DELETE FROM eule.set s WHERE s.collection_id = cid AND s.id = sid;
    ELSE
        PERFORM eule._drop_empty_sets(cid, ARRAY[sid]);
    END IF;
    RETURN n1 + n2;
END $$;
COMMENT ON FUNCTION eule.remove(text, text, text[]) IS
    'Remove elements from a set (all of them when elements is NULL); returns how many were removed';

CREATE OR REPLACE FUNCTION eule.drop_collection(collection text)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
    DELETE FROM eule.collection c WHERE c.name = drop_collection.collection;  -- cascata
    RETURN FOUND;
END $$;
COMMENT ON FUNCTION eule.drop_collection(text) IS 'Delete a collection with its sets and elements';

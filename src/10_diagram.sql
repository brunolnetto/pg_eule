-- ==============================================================================
-- pg_eule — diagrama ad hoc (sem coleção)
-- ==============================================================================
-- O algoritmo inteiro são dois GROUP BY: (1) por elemento, o array ordenado dos
-- conjuntos que o contêm; (2) por esse array, os elementos — cada grupo é uma região
-- do diagrama de Euler (elementos que estão exatamente naqueles conjuntos).
-- ==============================================================================

-- diagram_of(query): diagrama de qualquer consulta cujas duas primeiras colunas são
-- (conjunto, elemento), de qualquer tipo (convertidos para text). NULLs são ignorados
-- e pares repetidos contam uma vez. A consulta roda com os privilégios de quem chama.
CREATE OR REPLACE FUNCTION eule.diagram_of(query text)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF query IS NULL THEN
        RAISE EXCEPTION 'eule.diagram_of: query must not be NULL';
    END IF;
    RETURN QUERY EXECUTE format($q$
        WITH src AS (
            SELECT DISTINCT q.s::text AS set_key, q.e::text AS element
            FROM (%s) AS q (s, e)
            WHERE q.s IS NOT NULL AND q.e IS NOT NULL
        ), by_element AS (
            SELECT element, array_agg(set_key ORDER BY set_key) AS sets
            FROM src GROUP BY element
        )
        SELECT array_to_string(sets, ','), sets,
               array_agg(element ORDER BY element), count(*)
        FROM by_element
        GROUP BY sets
        ORDER BY cardinality(sets) DESC, sets
    $q$, query);
END $$;
COMMENT ON FUNCTION eule.diagram_of(text) IS
    'Euler regions of any query whose first two columns are (set_key, element)';

-- diagram(jsonb): mesma entrada da lib Python — {"A": [1, 2], "B": [2, 3]}.
-- Elementos viram text: 1 e "1" são o mesmo elemento.
CREATE OR REPLACE FUNCTION eule.diagram(input jsonb)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE plpgsql STABLE AS $$
DECLARE
    bad text;
BEGIN
    IF jsonb_typeof(diagram.input) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'eule.diagram: expected a JSON object of arrays, got %',
            coalesce(jsonb_typeof(diagram.input), 'NULL')
            USING HINT = 'Example: eule.diagram(''{"A": [1, 2], "B": [2, 3]}'')';
    END IF;
    SELECT j.key INTO bad FROM jsonb_each(diagram.input) j
    WHERE jsonb_typeof(j.value) <> 'array' LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'eule.diagram: set "%" is not a JSON array', bad;
    END IF;
    RETURN QUERY SELECT * FROM eule.diagram_of(format(
        'SELECT j.key, e FROM jsonb_each(%L::jsonb) j, jsonb_array_elements_text(j.value) e',
        diagram.input));
END $$;
COMMENT ON FUNCTION eule.diagram(jsonb) IS
    'Euler regions of a JSON object of arrays, e.g. {"A": [1, 2], "B": [2, 3]}';

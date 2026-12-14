-- ==============================================================================
-- pg_eule — diagrama a partir de assinaturas, e diagrama ad hoc (sem coleção)
-- ==============================================================================

-- Núcleo comum: `ctes` define duas relações, sigs(element, sig) e dict(id, set_key).
-- Cada região é um grupo de elementos com a mesma assinatura; os nomes dos
-- conjuntos saem do dicionário, com a palavra e o bit de cada conjunto calculados
-- uma vez só. Ordem: regiões com mais conjuntos primeiro, depois pelos nomes.
CREATE OR REPLACE FUNCTION eule._regions(ctes text)
RETURNS TABLE (region_key text, sets text[], elements text[], element_count bigint)
LANGUAGE plpgsql STABLE AS $$
BEGIN
    RETURN QUERY EXECUTE format($q$
        WITH %s,
        bits AS MATERIALIZED (
            SELECT d.id / 64 + 1 AS w, 1::bigint << (d.id %% 64) AS bit, d.set_key FROM dict d
        ),
        r AS (
            SELECT s.sig, array_agg(s.element ORDER BY s.element) AS els, count(*) AS n
            FROM sigs s GROUP BY s.sig
        )
        SELECT array_to_string(x.names, ','), x.names, r.els, r.n
        FROM r
        CROSS JOIN LATERAL (
            SELECT array_agg(b.set_key ORDER BY b.set_key) AS names
            FROM bits b WHERE r.sig[b.w] & b.bit <> 0
        ) x
        ORDER BY cardinality(x.names) DESC, x.names
    $q$, ctes);
END $$;

-- Assinaturas por elemento a partir de pares (element, id): bits agregados por
-- palavra com o bit_or nativo; com uma palavra (até 64 conjuntos) ou palavras
-- contíguas, o array sai de um agregado nativo, sem chamada de função por elemento.
CREATE OR REPLACE FUNCTION eule._sigs_sql(pairs text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT format($q$
        SELECT p.element,
               CASE WHEN max(p.w) = 0 THEN ARRAY[bit_or(p.bits)]
                    -- palavras contíguas 0..max: o array sai direto, sem lacunas a preencher
                    WHEN count(*) = max(p.w) + 1 THEN array_agg(p.bits ORDER BY p.w)
                    ELSE eule._sig_from_words(array_agg(p.w), array_agg(p.bits)) END AS sig
        FROM (
            SELECT x.element, x.id / 64 AS w, bit_or(1::bigint << (x.id %% 64)) AS bits
            FROM (%s) AS x (element, id)
            GROUP BY 1, 2
        ) p
        GROUP BY p.element
    $q$, pairs)
$$;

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
    RETURN QUERY SELECT * FROM eule._regions(format($q$
        src AS MATERIALIZED (
            SELECT q.s::text AS set_key, q.e::text AS element
            FROM (%s) AS q (s, e)
            WHERE q.s IS NOT NULL AND q.e IS NOT NULL
        ),
        dict AS MATERIALIZED (
            SELECT (row_number() OVER (ORDER BY k.set_key) - 1)::int AS id, k.set_key
            FROM (SELECT DISTINCT set_key FROM src) k
        ),
        sigs AS (%s)
    $q$, query, eule._sigs_sql(
        'SELECT src.element, dict.id FROM src JOIN dict USING (set_key)')));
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

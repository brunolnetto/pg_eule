-- ==============================================================================
-- pg_eule — schema e tabelas
-- ==============================================================================
-- Coleção: um universo nomeado de conjuntos. Cada linha de eule.membership diz que
-- `element` pertence ao conjunto `set_key` da coleção. eule.region guarda o cache do
-- diagrama (regiões disjuntas) e só vale enquanto a coleção não estiver `stale`.
-- ==============================================================================

CREATE SCHEMA IF NOT EXISTS eule;
COMMENT ON SCHEMA eule IS 'pg_eule: Euler diagrams (disjoint, non-empty set regions) in native PostgreSQL';

-- Metadados por coleção. A linha é criada pelos triggers de eule.membership, então
-- carregar dados com INSERT/COPY direto na tabela funciona sem passo prévio.
CREATE TABLE IF NOT EXISTS eule.collection (
    name         text PRIMARY KEY,
    created_at   timestamptz NOT NULL DEFAULT now(),
    changed_at   timestamptz NOT NULL DEFAULT now(),
    refreshed_at timestamptz,
    stale        boolean NOT NULL DEFAULT true
);
COMMENT ON TABLE eule.collection IS 'Named universes of sets; stale = region cache is out of date';

CREATE TABLE IF NOT EXISTS eule.membership (
    collection text NOT NULL,
    set_key    text NOT NULL,
    element    text NOT NULL,
    PRIMARY KEY (collection, set_key, element)
);
COMMENT ON TABLE eule.membership IS 'Set membership: element belongs to set_key in collection';
-- "Em quais conjuntos está o elemento X?" e a agregação por elemento
CREATE INDEX IF NOT EXISTS membership_element_idx ON eule.membership (collection, element);

-- Cache do diagrama: uma linha por região não-vazia. A identidade da região é o array
-- ordenado dos conjuntos (não a string "A,B", ambígua se uma chave tiver vírgula).
CREATE TABLE IF NOT EXISTS eule.region (
    collection    text   NOT NULL REFERENCES eule.collection (name) ON DELETE CASCADE,
    sets          text[] NOT NULL,
    elements      text[] NOT NULL,
    element_count bigint NOT NULL,
    PRIMARY KEY (collection, sets)
);
COMMENT ON TABLE eule.region IS 'Cached Euler regions (see eule.refresh); valid only while the collection is not stale';
CREATE INDEX IF NOT EXISTS region_sets_gin ON eule.region USING gin (sets);

-- ------------------------------------------------------------------------------
-- Invalidação: qualquer escrita em membership marca as coleções afetadas como stale
-- (e cria a linha da coleção se for nova). Triggers por comando, com tabelas de
-- transição: um COPY de 1M linhas dispara um UPDATE, não 1M.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION eule._touch_collections()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        INSERT INTO eule.collection AS c (name)
        SELECT DISTINCT collection FROM new_rows
        ON CONFLICT (name) DO UPDATE SET stale = true, changed_at = now();
    END IF;
    IF TG_OP IN ('DELETE', 'UPDATE') THEN
        UPDATE eule.collection c SET stale = true, changed_at = now()
        WHERE c.name IN (SELECT DISTINCT collection FROM old_rows);
    END IF;
    RETURN NULL;
END $$;

-- Tabelas de transição exigem um trigger por evento
CREATE OR REPLACE TRIGGER membership_touch_ins AFTER INSERT ON eule.membership
    REFERENCING NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION eule._touch_collections();
CREATE OR REPLACE TRIGGER membership_touch_upd AFTER UPDATE ON eule.membership
    REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows
    FOR EACH STATEMENT EXECUTE FUNCTION eule._touch_collections();
CREATE OR REPLACE TRIGGER membership_touch_del AFTER DELETE ON eule.membership
    REFERENCING OLD TABLE AS old_rows
    FOR EACH STATEMENT EXECUTE FUNCTION eule._touch_collections();

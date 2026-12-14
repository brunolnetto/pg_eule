-- ==============================================================================
-- pg_eule — instalação por script (sem CREATE EXTENSION)
-- ==============================================================================
--   psql -v ON_ERROR_STOP=1 -f pg_eule.sql
-- Idempotente: pode rodar de novo sobre uma instalação existente.
-- A extensão (sql/pg_eule--<versão>.sql) é gerada destes mesmos módulos por
-- scripts/build_extension.sh.
-- ==============================================================================
\ir src/00_schema.sql
\ir src/05_signature.sql
\ir src/10_diagram.sql
\ir src/20_collections.sql
\ir src/30_queries.sql
\ir src/40_generate.sql

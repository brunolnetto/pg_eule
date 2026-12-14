# PostgreSQL com pg_eule instalado (extensão só SQL: basta copiar os arquivos).
# Gere sql/ antes com `make`.
ARG PG_MAJOR=17
FROM postgres:${PG_MAJOR}-bookworm
COPY pg_eule.control sql/pg_eule--*.sql /usr/share/postgresql/${PG_MAJOR}/extension/

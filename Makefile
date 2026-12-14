# ==============================================================================
# pg_eule — extensão (PGXS, só SQL)
# ==============================================================================
#   make && sudo make install          # arquivos em $(pg_config --sharedir)/extension
#   psql -c 'CREATE EXTENSION pg_eule'
#   make test                          # suíte (instalação por script)
#   make test-extension                # suíte contra a extensão instalada
#
# sql/pg_eule--<versão>.sql é gerado de pg_eule.sql + src/ por
# scripts/build_extension.sh.
# ==============================================================================
EXTENSION    = pg_eule
EXTVERSION   = $(shell sed -n "s/^default_version = '\(.*\)'/\1/p" $(EXTENSION).control)

EXT_SCRIPT   = sql/$(EXTENSION)--$(EXTVERSION).sql
DATA_built   = $(EXT_SCRIPT)
EXTRA_CLEAN  = sql

PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

$(EXT_SCRIPT): $(EXTENSION).sql $(wildcard src/*.sql) scripts/build_extension.sh
	@mkdir -p sql
	bash scripts/build_extension.sh > $@.tmp && mv $@.tmp $@

.PHONY: test test-extension
test:
	tests/run.sh

test-extension:
	INSTALL=extension tests/run.sh

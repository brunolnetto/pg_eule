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
# Upgrades: o script de instalação é idempotente (CREATE OR REPLACE / IF NOT
# EXISTS), então cada upgrade é o próprio script completo da nova versão.
# Uma versão que remova ou renomeie objetos precisa de um script próprio.
UPGRADE_FROM = 0.2.0
UPGRADES     = $(foreach v,$(UPGRADE_FROM),sql/$(EXTENSION)--$(v)--$(EXTVERSION).sql)
DATA_built   = $(EXT_SCRIPT) $(UPGRADES)
EXTRA_CLEAN  = sql

PG_CONFIG ?= pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)

$(EXT_SCRIPT): $(EXTENSION).sql $(wildcard src/*.sql) scripts/build_extension.sh
	@mkdir -p sql
	bash scripts/build_extension.sh > $@.tmp && mv $@.tmp $@

$(UPGRADES): $(EXT_SCRIPT)
	cp $< $@

.PHONY: test test-extension
test:
	tests/run.sh

test-extension:
	INSTALL=extension tests/run.sh

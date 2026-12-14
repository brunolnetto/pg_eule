# pg_eule

Euler diagrams in native PostgreSQL: decompose overlapping sets into **disjoint, non-empty regions**, without leaving the database.

SQL port of the [eule](https://github.com/trouchet/eule) Python library. Same input shape, same regions, same boundaries. Parity is checked against the Python library in the test suite.

```sql
SELECT region_key, elements
FROM eule.diagram('{"A": [1,2,3,4], "B": [2,3,5,6], "C": [3,4,6,7]}');

 region_key | elements
------------+----------
 A,B,C      | {3}
 A,B        | {2}
 A,C        | {4}
 B,C        | {6}
 A          | {1}
 B          | {5}
 C          | {7}
```

Each element lands in exactly one region: the region of *exactly* the sets that contain it.

## TL;DR

- **Ad hoc**: `eule.diagram(jsonb)` for literal sets, `eule.diagram_of(query)` for any query that returns `(set, element)`.
- **Collections**: named universes, loaded in bulk with `eule.load(collection, query)` or incrementally with `eule.add` / `eule.remove`. Each element stores a bitmask of its sets, so `eule.regions()` is always current: there is no cache to refresh.
- **Analysis**: `boundaries` (neighbouring sets), `match` (sets contained in items), `containing` (sets containing items), `locate` (region of an element).
- **Synthetic data**: `eule.generate('demo', sets => 20, elements => 10000)` for demos and benchmarks.
- Pure SQL/PL/pgSQL, PostgreSQL 14+, no superuser required to install.

## Installation

```bash
make && sudo make install
psql -c 'CREATE EXTENSION pg_eule'
```

Without `make install`, install as a plain script (idempotent):

```bash
psql -v ON_ERROR_STOP=1 -f pg_eule.sql
```

Docker: `make && docker compose up -d`, then connect with `psql -h localhost -p 5433 -U eule -d eule` (password `eule`).

## How it works

Each set gets a small integer id, and each element a **signature**: a `bigint[]` bitmask of the ids of the sets containing it (id *k* is bit *k* mod 64 of word *k*/64 + 1, so there is no limit on the number of sets). Then:

1. Build the signatures with `bit_or`, one aggregate per 64-set word.
2. Group elements by signature. Each group is one region.

Collections keep the signatures in `eule.element (collection_id, element, sig)`. `add` and `remove` only flip bits of the elements involved, and an index on `(collection_id, sig, element)` hands `regions()` the elements already grouped. `boundaries`, `match` and `containing` are bitwise aggregates over the distinct signatures, never a join of memberships.

A region is identified by its `sets` array (`{A,B}`). `region_key` (`'A,B'`) is a convenience string for display; when a set key contains a comma, use `sets`.

## API (`eule` schema)

### Ad hoc

| Function | Returns |
|---|---|
| `diagram(input jsonb)` | `(region_key, sets, elements, element_count)` for `{"set": [elements...]}` |
| `diagram_of(query text)` | same, for any query whose first two columns are `(set_key, element)` |

```sql
-- Which customers bought in which channels?
SELECT * FROM eule.diagram_of($$ SELECT channel, customer_id FROM orders $$);
```

Elements and set keys are compared as `text` (`1` and `"1"` are the same element). NULLs are ignored and repeated pairs count once. `diagram_of` runs the query with the caller's privileges.

### Collections

| Function | Does |
|---|---|
| `load(collection, query text)` | bulk load: adds every `(set_key, element)` pair of the query (creates the collection); returns how many elements changed |
| `add(collection, set_key, elements text[])` | add elements to a set (creates the collection); returns how many memberships were new |
| `remove(collection, set_key, elements text[] DEFAULT NULL)` | remove elements; `NULL` removes the whole set |
| `generate(collection, sets int, elements int, p float8 DEFAULT 0.3, seed bigint DEFAULT 0)` | synthetic collection: `SET_0…` × `ELEM_1…`, each element in each set with probability `p`; the same seed always gives the same collection |
| `drop_collection(collection)` | delete the collection, its sets and elements |
| `regions(collection)` | the diagram, always current |
| `boundaries(collection)` | `(set_key, neighbors)`: sets sharing at least one region; `{}` when isolated |
| `match(collection, items text[])` | sets whose elements are **all in** `items` (same as `Euler.match`) |
| `containing(collection, items text[])` | sets that **contain every** item (empty `items`: all sets) |
| `locate(collection, elements text[])` | `(element, sets)`: the region of each element; `{}` when absent |

Views: `eule.collections (name, sets, elements, memberships, regions, created_at, changed_at)` and `eule.membership (collection, set_key, element)`, one row per pair, read-only.

```sql
CREATE TEMP TABLE staging (tag text, item text);
COPY staging FROM '/data/tags.csv' CSV;
SELECT eule.load('tags', 'SELECT tag, item FROM staging');
SELECT * FROM eule.regions('tags') WHERE cardinality(sets) > 1;
SELECT * FROM eule.boundaries('tags');
```

`load` runs the query with the caller's privileges. Writes lock the collection row, so concurrent writers to one collection are serialized; different collections do not block each other. Freed set ids are reused by the next new set.

**Backup.** `collection`, `set` and `element` are included in `pg_dump`.

**Upgrading.** From 0.2 on, `ALTER EXTENSION pg_eule UPDATE` keeps your collections (the suite checks 0.2.0 → 0.3.0 on every PostgreSQL version in CI).

**From 0.1.** 0.2 changes the storage and the API (`membership` is now a view; `refresh`, `refresh_all` and the cache are gone). There is no upgrade script: export the pairs with `SELECT * FROM eule.membership` *before* upgrading, `DROP EXTENSION pg_eule`, install 0.2 and `eule.load` them back.

## Tests

```bash
make test                                # script install, PSQL defaults to "psql -d postgres"
make install && make test-extension      # CREATE EXTENSION, then DROP EXTENSION must leave nothing
scripts/install_version.sh 0.2.0 && INSTALL=upgrade FROM=0.2.0 tests/run.sh   # ALTER EXTENSION UPDATE from 0.2.0
PSQL="psql -h localhost -U postgres -d postgres" tests/run.sh tests/test_diagram.sh
```

`tests/test_parity.sh` compares `eule.diagram` and `eule.boundaries` against the Python library on random sets, a quarter of them with 30 to 90 sets (`pip install "eule>=2"`; skipped when absent; `PARITY_SEED`, `PARITY_CASES`, `PYTHON`).

## Benchmark

`psql -f bench/sweep.sql` sweeps sets × elements × membership probability. It records load, `regions`, `boundaries`, `containing` and single-`add` timings in `eule_bench.result`. The sweep is inherited from the original `euler_sql` experiment.

0.1 → 0.2, PostgreSQL 16 on a laptop, 50k elements, each in each set with p = 0.3, median of 5 runs (single runs for writes), full result consumed, in ms:

| operation | 20 sets, 0.1 | 20 sets, 0.2 | 40 sets, 0.1 | 40 sets, 0.2 |
|---|---:|---:|---:|---:|
| bulk load (300k / 600k pairs) | 7189 | 3082 | 27358 | 4348 |
| `regions` (0.1: after `refresh`, which cost 3551 / 6450) | 526 | 769 | 1131 | 1248 |
| `regions` right after an `add` | 1928 | 1248 | 2314 | 1040 |
| `boundaries` | 3074 | 393 | 27042 | 290 |
| `match` (1000 items) | 5518 | 149 | 11752 | 67 |
| `containing` | 214 | 8 | 317 | 4 |
| `add` (1 element) | 18 | 22 | 107 | 13 |

`regions` on a quiet collection is the one read where 0.1 (a precomputed cache) can still be faster: when nearly every element is its own region, 0.2 spends its time naming each region. In exchange it is always current, and 0.1 paid a full `refresh` after every write. Timings on a shared machine vary by ±30%.

## Roadmap

- **0.3**: faster `regions` naming for collections where almost every element is its own region (byte lookup tables, as `boundaries` already does). Continuous sets via multiranges (`int4multirange`, `tstzmultirange`, …) and optional PostGIS geometries, mirroring eule's interval and shapely adapters.

## License

MIT

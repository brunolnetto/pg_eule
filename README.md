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
- **Collections**: named universes stored in `eule.membership`. You can load them with `eule.add`, `INSERT` or `COPY`. A region cache is invalidated by triggers, and `eule.regions()` is always correct, cached or not.
- **Analysis**: `boundaries` (neighbouring sets), `match` (sets contained in items), `containing` (sets containing items), `locate` (region of an element).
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

The whole algorithm is two `GROUP BY`s:

1. For each element, aggregate the sorted array of the sets containing it.
2. Group elements by that array. Each group is one region.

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
| `add(collection, set_key, elements text[])` | add elements to a set (creates the collection); returns how many were new |
| `remove(collection, set_key, elements text[] DEFAULT NULL)` | remove elements; `NULL` removes the whole set |
| `drop_collection(collection)` | delete memberships, cache and metadata |
| `refresh(collection)` / `refresh_all(only_stale DEFAULT true)` | rebuild the region cache |
| `regions(collection)` | the diagram: from the cache when fresh, computed live when stale |
| `boundaries(collection)` | `(set_key, neighbors)`: sets sharing at least one region; `{}` when isolated |
| `match(collection, items text[])` | sets whose elements are **all in** `items` (same as `Euler.match`) |
| `containing(collection, items text[])` | sets that **contain every** item (empty `items`: all sets) |
| `locate(collection, elements text[])` | `(element, sets)`: the region of each element; `{}` when absent |

View `eule.collections` gives sizes and cache state per collection.

```sql
COPY eule.membership (collection, set_key, element) FROM '/data/tags.csv' CSV;
SELECT eule.refresh('tags');          -- optional: regions() is correct either way
SELECT * FROM eule.regions('tags') WHERE cardinality(sets) > 1;
SELECT * FROM eule.boundaries('tags');
```

**Cache semantics.** Every write to `eule.membership` (any `INSERT`, `UPDATE`, `DELETE`, `COPY`) marks the affected collections `stale` through statement-level triggers. Those triggers also create the collection row when it is new. `regions()` never serves a stale cache. `refresh()` locks the collection row, so a concurrent write either lands before the refresh reads or leaves the collection stale again.

**Backup.** `collection` and `membership` are included in `pg_dump`. The cache is not: restored collections come back stale, and `eule.refresh_all()` rebuilds them.

## Tests

```bash
make test                                # script install, PSQL defaults to "psql -d postgres"
make install && make test-extension      # CREATE EXTENSION, then DROP EXTENSION must leave nothing
PSQL="psql -h localhost -U postgres -d postgres" tests/run.sh tests/test_diagram.sh
```

`tests/test_parity.sh` compares `eule.diagram` and `eule.boundaries` against the Python library on random sets (`pip install eule`; skipped when absent; `PARITY_SEED`, `PARITY_CASES`).

## Benchmark

`psql -f bench/sweep.sql` sweeps sets × elements × membership probability. It records load, live computation, refresh and cached-read timings in `eule_bench.result`. The sweep is inherited from the original `euler_sql` experiment.

## Roadmap

- **0.2**: incremental cache maintenance. A membership change only moves elements between regions, so the full refresh would no longer be needed. Bitmask region identity (`bigint`) for up to 64 sets.
- **0.3**: continuous sets via multiranges (`int4multirange`, `tstzmultirange`, …) and optional PostGIS geometries, mirroring eule's interval and shapely adapters.

## License

MIT

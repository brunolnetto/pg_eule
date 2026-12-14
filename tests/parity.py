"""Gera conjuntos aleatórios e compara o diagrama da lib Python eule com eule.diagram.

  python3 tests/parity.py <seed> <n_casos>   → imprime JSON {"cases": [...]} na saída
Cada caso: {"input": {...}, "regions": {"A,B": ["2"], ...}, "boundaries": {...}}
"""
import json
import random
import sys
import warnings

from eule import Euler, euler

warnings.filterwarnings('ignore')

seed, n_cases = int(sys.argv[1]), int(sys.argv[2])
rng = random.Random(seed)
cases = []
for _ in range(n_cases):
    # um quarto dos casos com 30 a 90 conjuntos: assinaturas de várias palavras
    n_sets = rng.randint(30, 90) if rng.random() < 0.25 else rng.randint(1, 6)
    universe = list(range(rng.randint(1, 40) if n_sets <= 6 else rng.randint(40, 120)))
    sets = {f"S{i}": sorted(rng.sample(universe, rng.randint(1, len(universe))))
            for i in range(n_sets)}
    regions = {",".join(sorted(k)): sorted(str(e) for e in v) for k, v in euler(sets).items()}
    bounds = Euler(sets).euler_boundaries()
    cases.append({"input": sets, "regions": regions, "boundaries": bounds})
json.dump({"cases": cases}, sys.stdout)

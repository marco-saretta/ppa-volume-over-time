#!/usr/bin/env bash
# verify_bilevel.sh: re-solve one of your main.py runs with the Julia bilevel (same data and settings) and compare.
#   bash mcp_julia/verify_bilevel.sh outputs/2026-12-14/19-38-49 [threads]
# Reads the data set, objective and binary flag from <run>/.hydra/config.yaml, writes Julia's solution to
# <run>/julia/, then prints the comparison (mcp_julia/compare_export.py). threads: default 0 = all cores.
set -euo pipefail
cd "$(dirname "$0")/.."                      # repo root
RUN="${1:?give the Hydra run folder, e.g. outputs/2026-12-14/19-38-49}"
THREADS="${2:-0}"
read -r NAME OBJ FORM < <(.venv/bin/python - "$RUN" <<'PY'
import sys
from omegaconf import OmegaConf
s = OmegaConf.load(f"{sys.argv[1]}/.hydra/config.yaml").simulations
print(f"{s.data.scenarios}_sc_{s.data.weeks}_weeks_seed{s.data.seed}", s.model.NBS.objective,
      "binary" if s.model.binary_expansion.do else "bilinear")
PY
)
echo "run $RUN: data $NAME, objective $OBJ, $FORM, threads $THREADS"
julia --project=mcp_julia mcp_julia/src/run_bilevel.jl "$NAME" "$OBJ" "$FORM" "$RUN/julia" "$THREADS"
.venv/bin/python mcp_julia/compare_export.py "$RUN" "$RUN/julia" | tee "$RUN/julia/compare.txt"

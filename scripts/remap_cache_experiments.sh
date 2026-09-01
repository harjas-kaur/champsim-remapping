#!/bin/bash
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRACE_DIR="$ROOT_DIR/dpc3_traces"
OUTDIR="$ROOT_DIR/results_remap_experiments"
BACKUP_FILE="$ROOT_DIR/inc/cache.h.bak"
LOGDIR="$OUTDIR/logs"

mkdir -p "$LOGDIR"

# Stable traces; chosen based on previous successful completion.
TRACES=(
  "605.mcf_s-1536B.champsimtrace.xz"
  "445.gobmk-17B.champsimtrace.xz"
  "473.astar-153B.champsimtrace.xz"
)

L2_SET_VALUES=(512 1024 2048)
LLC_WAY_VALUES=(16 32)
WARMUP="${WARMUP:-1000000}"
SIM="${SIM:-50000000}"

CONFIGS=()
for L2_SET in "${L2_SET_VALUES[@]}"; do
  for LLC_WAY in "${LLC_WAY_VALUES[@]}"; do
    case "${L2_SET}|${LLC_WAY}" in
      "1024|16") CONFIGS+=("baseline|${L2_SET}|8|2048|${LLC_WAY}") ;;
      "512|16")  CONFIGS+=("smaller_l2|${L2_SET}|8|2048|${LLC_WAY}") ;;
      "2048|16") CONFIGS+=("larger_l2|${L2_SET}|8|2048|${LLC_WAY}") ;;
      "1024|32") CONFIGS+=("larger_llc_assoc|${L2_SET}|8|2048|${LLC_WAY}") ;;
      *) CONFIGS+=("sweep_l2${L2_SET}_llc${LLC_WAY}|${L2_SET}|8|2048|${LLC_WAY}") ;;
    esac
  done
done

cp "$ROOT_DIR/inc/cache.h" "$BACKUP_FILE"

restore_state() {
  if [ -f "$BACKUP_FILE" ]; then
    cp "$BACKUP_FILE" "$ROOT_DIR/inc/cache.h"
  fi
  make -C "$ROOT_DIR" clean >/dev/null 2>&1 || true
}

trap restore_state EXIT

apply_config() {
  local l2_set="$1"
  local l2_way="$2"
  local llc_set="$3"
  local llc_way="$4"

  python3 - "$ROOT_DIR/inc/cache.h" "$l2_set" "$l2_way" "$llc_set" "$llc_way" <<'PY'
import sys
path, l2_set, l2_way, llc_set, llc_way = sys.argv[1:6]
with open(path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

replacements = {
    "#define L2C_SET": f"#define L2C_SET {l2_set}",
    "#define L2C_WAY": f"#define L2C_WAY {l2_way}",
    "#define LLC_SET": f"#define LLC_SET NUM_CPUS*{llc_set}",
    "#define LLC_WAY": f"#define LLC_WAY {llc_way}",
}

updated = []
for line in lines:
    stripped = line.strip()
    for key, value in replacements.items():
        if stripped.startswith(key):
            line = value + "\n"
            break
    updated.append(line)

with open(path, 'w', encoding='utf-8') as f:
    f.write(''.join(updated))
PY
}

print_header() {
  printf '%-22s %-18s %-8s %-8s %-8s %-8s %-10s\n' \
    "TRACE" "CONFIG" "L2_SET" "L2_WAY" "LLC_SET" "LLC_WAY" "IPC"
  printf '%-22s %-18s %-8s %-8s %-8s %-8s %-10s\n' \
    "----------------------" "------------------" "--------" "--------" "--------" "--------" "----------"
}

print_header
printf '%s,%s,%s,%s,%s,%s,%s\n' "trace" "config" "l2_set" "l2_way" "llc_set" "llc_way" "ipc" > "$OUTDIR/summary.csv"

for TRACE in "${TRACES[@]}"; do
  if [ ! -f "$TRACE_DIR/$TRACE" ]; then
    echo "[missing-trace] $TRACE_DIR/$TRACE" >&2
    continue
  fi

  for ENTRY in "${CONFIGS[@]}"; do
    IFS='|' read -r NAME L2_SET L2_WAY LLC_SET LLC_WAY <<< "$ENTRY"

    apply_config "$L2_SET" "$L2_WAY" "$LLC_SET" "$LLC_WAY"

    echo "=== $TRACE :: $NAME ==="
    make -C "$ROOT_DIR" clean >/dev/null
    make -C "$ROOT_DIR" -j"$(nproc)" >/dev/null

    if [ ! -f "$ROOT_DIR/bin/champsim" ]; then
      echo "[build-failed] $NAME" >&2
      continue
    fi

    OUTFILE="$LOGDIR/${TRACE%.*}_${NAME}.txt"
    "$ROOT_DIR/bin/champsim" -warmup_instructions "$WARMUP" -simulation_instructions "$SIM" -traces "$TRACE_DIR/$TRACE" > "$OUTFILE" 2>&1

    IPC="NA"
    if grep -q "ChampSim completed all CPUs" "$OUTFILE"; then
      IPC=$(grep "^CPU 0 cumulative IPC:" "$OUTFILE" | tail -1 | sed -E 's/.*IPC: ([0-9.]+).*/\1/')
    elif grep -q "Caught signal" "$OUTFILE"; then
      IPC="INTERRUPTED"
    else
      IPC="INCOMPLETE"
    fi

    printf '%-22s %-18s %-8s %-8s %-8s %-8s %-10s\n' \
      "$TRACE" "$NAME" "$L2_SET" "$L2_WAY" "$LLC_SET" "$LLC_WAY" "$IPC"
    printf '%s,%s,%s,%s,%s,%s,%s\n' "$TRACE" "$NAME" "$L2_SET" "$L2_WAY" "$LLC_SET" "$LLC_WAY" "$IPC" >> "$OUTDIR/summary.csv"
    echo
  done
done

echo "=== Summary written to $OUTDIR/summary.csv ==="

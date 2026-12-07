#!/bin/bash
set -u

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRACE_DIR="$ROOT_DIR/dpc3_traces"
OUTDIR="$ROOT_DIR/results_remap_experiments"
BACKUP_FILE="$ROOT_DIR/inc/cache.h.bak"
LOGDIR="$OUTDIR/logs"

mkdir -p "$LOGDIR"

TRACES=(
  "444.namd-120B.champsimtrace.xz"
  "445.gobmk-17B.champsimtrace.xz"
  "473.astar-153B.champsimtrace.xz"
  "605.mcf_s-1536B.champsimtrace.xz"
)

L2_SET="${L2_SET:-1024}"
L2_WAY="${L2_WAY:-8}"
LLC_SET="${LLC_SET:-2048}"
LLC_WAY="${LLC_WAY:-16}"
WARMUP="${WARMUP:-1000000}"
SIM="${SIM:-10000000}"

MODES=("baseline" "remap")

cp "$ROOT_DIR/inc/cache.h" "$BACKUP_FILE"

restore_state() {
  if [ -f "$BACKUP_FILE" ]; then
    cp "$BACKUP_FILE" "$ROOT_DIR/inc/cache.h"
    rm -f "$BACKUP_FILE"
  fi
}

trap restore_state EXIT

apply_config() {
  local mode="$1"
  local l2_set="$2"
  local l2_way="$3"
  local llc_set="$4"
  local llc_way="$5"

  python3 - "$ROOT_DIR/inc/cache.h" "$mode" "$l2_set" "$l2_way" "$llc_set" "$llc_way" <<'PY'
import sys
path, mode, l2_set, l2_way, llc_set, llc_way = sys.argv[1:7]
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
    if stripped in ("#define ENABLE_REMAP", "// #define ENABLE_REMAP"):
        line = "#define ENABLE_REMAP\n" if mode == "remap" else "// #define ENABLE_REMAP\n"
    else:
        for key, value in replacements.items():
            if stripped.startswith(key):
                line = value + "\n"
                break
    updated.append(line)

with open(path, 'w', encoding='utf-8') as f:
    f.write(''.join(updated))
PY
}

printf '%-34s %-10s %-8s %-8s %-10s %-12s %-12s\n' \
  "TRACE" "MODE" "L2" "LLC" "IPC" "L2C_MISS" "LLC_MISS"
printf '%-34s %-10s %-8s %-8s %-10s %-12s %-12s\n' \
  "----------------------------------" "----------" "--------" "--------" "----------" "------------" "------------"
printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
  "trace" "mode" "l2_set" "l2_way" "llc_set" "llc_way" "ipc" "l2c_misses" "llc_misses" > "$OUTDIR/summary.csv"

for MODE in "${MODES[@]}"; do
  apply_config "$MODE" "$L2_SET" "$L2_WAY" "$LLC_SET" "$LLC_WAY"
  make -C "$ROOT_DIR" clean >/dev/null
  make -C "$ROOT_DIR" -j"$(nproc)" >/dev/null

  if [ ! -f "$ROOT_DIR/bin/champsim" ]; then
    echo "[build-failed] $MODE" >&2
    exit 1
  fi

  for TRACE in "${TRACES[@]}"; do
    if [ ! -f "$TRACE_DIR/$TRACE" ]; then
      echo "[missing-trace] $TRACE_DIR/$TRACE" >&2
      continue
    fi

    OUTFILE="$LOGDIR/${TRACE%.champsimtrace.xz}_${MODE}.txt"
    "$ROOT_DIR/bin/champsim" -warmup_instructions "$WARMUP" -simulation_instructions "$SIM" -traces "$TRACE_DIR/$TRACE" > "$OUTFILE" 2>&1 &
  done
  wait

  for TRACE in "${TRACES[@]}"; do
    OUTFILE="$LOGDIR/${TRACE%.champsimtrace.xz}_${MODE}.txt"
    [ -f "$OUTFILE" ] || continue

    IPC="INCOMPLETE"
    L2_MISS="NA"
    LLC_MISS="NA"
    if grep -q "ChampSim completed all CPUs" "$OUTFILE"; then
      IPC=$(grep "^CPU 0 cumulative IPC:" "$OUTFILE" | tail -1 | sed -E 's/.*IPC: ([0-9.]+).*/\1/')
      L2_MISS=$(grep "^L2C TOTAL" "$OUTFILE" | tail -1 | sed -E 's/.*MISS:[[:space:]]*([0-9]+).*/\1/')
      LLC_MISS=$(grep "^LLC TOTAL" "$OUTFILE" | tail -1 | sed -E 's/.*MISS:[[:space:]]*([0-9]+).*/\1/')
    fi

    printf '%-34s %-10s %-8s %-8s %-10s %-12s %-12s\n' \
      "${TRACE%.champsimtrace.xz}" "$MODE" "${L2_SET}x${L2_WAY}" "${LLC_SET}x${LLC_WAY}" "$IPC" "$L2_MISS" "$LLC_MISS"
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
      "$TRACE" "$MODE" "$L2_SET" "$L2_WAY" "$LLC_SET" "$LLC_WAY" "$IPC" "$L2_MISS" "$LLC_MISS" >> "$OUTDIR/summary.csv"
  done
done

echo "=== Summary written to $OUTDIR/summary.csv ==="

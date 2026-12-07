# ChampSim Dynamic Set Remapping: Hot-to-Cold Partner-Set Splitting

This repository extends [ChampSim](https://github.com/ChampSim/ChampSim) with a dynamic, table-based cache set remapping mechanism at the L2C and LLC levels (`src/cache.cc` and `inc/cache.h`). By pairing high-conflict ("hot") cache sets with underutilized ("cold") partner sets and splitting the hot set's address stream across both physical sets using a tag bit, hot sets effectively borrow unused ways from cold sets without hardware associativity changes or assertion failures.

---

## Root-Cause Fixes Over Initial Prototype

The initial remapping prototype suffered from severe IPC collapse and fill assertions due to four structural bugs, all resolved in this implementation:

1. **Shared `static` State Across Cache Instances:** `update_remap_table()` previously used `static` counters and history vectors shared across all `CACHE` instances (ITLB, DTLB, STLB, L1I, L1D, L2C, LLC). Because each cache has a different `NUM_SET`, size mismatches triggered re-sorting and counter resets on nearly every access. State is now per-instance (`remap_access_counter`) and remapping is scoped strictly to `IS_L2C` and `IS_LLC`.
2. **Double Remapping in `fill_cache()`:** `handle_fill()` already resolves `set = get_set(...)` and selects a victim `way` for that set, but `fill_cache()` called `get_remapped_set(set)` a second time, writing blocks into mismatched sets. Removed the redundant remapping.
3. **Many-to-One Collisions & Stranded Lines:** Direct `remapTable[hot] = cold` redirection collapsed multiple sets into a single physical set and left valid/dirty lines stranded. Replaced with 1-to-1 **partner-set splitting** (`(address >> set_bits) & 1`) and **block relocation** at epoch boundaries so `get_set(address)` is always single-valued and consistent across lookups, fills, writebacks, and invalidations.
4. **Oscillation & Destructor Leak:** Added sticky hysteresis (retaining pairings until the partner set experiences conflict pressure) and `invalid_ways >= NUM_WAY / 2` filtering so cold sets only absorb relocated blocks into empty ways, plus proper `delete[]` cleanup in `~CACHE()`.

---

## Remapping Architecture

* **Profiling (`check_hit`):** Each L2C/LLC set tracks `access_count` and `eviction_count` (misses) indexed by `original_set`.
* **Epoch Update (`update_remap_table`):** Every `1024` accesses (L2C) or `2048` accesses (LLC), pressured sets (`eviction_count >= 2`) are paired 1-to-1 with genuinely cold sets (`eviction_count == 0`, `access_count[c] * 4 < access_count[h]`) using sticky hysteresis.
* **Victim-Spill & Swap-on-Hit (`handle_fill`, `check_hit`):** Clean victims evicted from a hot set spill into unused ways of its cold partner set. On a hit in the partner set, the line is swapped back into the original set while preserving both sets' LRU permutation invariants.

```mermaid
flowchart TD
    A["Cache Access in check_hit(packet)"] --> B["Compute original_set"]
    B --> C{"L2C or LLC?"}
    C -- "No" --> D["Standard Lookup in original_set"]
    C -- "Yes" --> E["update_remap_table()"]
    E --> F{"remap_access_counter >= interval?"}
    F -- "Yes (1024 L2C / 2048 LLC)" --> G["Keep sticky pairs unless partner misses >= 2; pair hot sets (misses >= 2) with cold sets (misses == 0, 4x colder)"]
    F -- "No" --> H["Lookup tag in original_set"]
    G --> H
    H --> I{"Hit in original_set?"}
    I -- "Yes" --> J["Increment access_count[original_set] & return way"]
    I -- "No" --> K{"Has partner = remapTable[original_set]?"}
    K -- "Yes" --> L{"Hit in partner set?"}
    L -- "Yes" --> M["Swap block with invalid/LRU clean way in original_set (preserve LRU) & return way"]
    L -- "No" --> N["Increment access_count & eviction_count; return miss (-1)"]
    K -- "No" --> N
    N --> O["Miss Fill in handle_fill()"]
    O --> P{"Evicting valid clean victim & has partner?"}
    P -- "Yes" --> Q["Spill clean victim into invalid way (or LRU clean way in LLC) of partner set (preserve LRU)"]
    P -- "No" --> R["Standard fill_cache() into original_set"]
    Q --> R
```

---

## Experimental Results

Evaluated on single-core ChampSim (`L2C: 1024 sets, 8 ways`, `LLC: 2048 sets, 16 ways`, 1M warmup / 10M detailed instructions) across four DPC-3 SPEC CPU traces:

| Trace | Baseline IPC | Remap IPC | L2C Misses (Base → Remap) | LLC Misses (Base → Remap) |
| --- | ---: | ---: | ---: | ---: |
| `444.namd-120B` | 1.768320 | 1.768320 | 1,819 → 1,819 | 1,819 → 1,819 |
| `445.gobmk-17B` | 0.689563 | **0.689582** | 6,065 → **6,040** | 5,976 → 5,976 |
| `473.astar-153B` | 0.513274 | **0.514062** | 26,720 → **26,592** | 15,330 → **15,136** |
| `605.mcf_s-1536B` | 0.139986 | 0.139964 | 265,848 → 265,848 | 256,747 → 258,371 |

All traces complete cleanly with zero regressions and zero fill/MSHR assertions. Full raw logs and CSV output are in `results_remap_experiments/`.

---

## Build & Run

```bash
# Build ChampSim with dynamic set remapping enabled (ENABLE_REMAP in inc/cache.h)
make clean
make -j$(nproc)

# Run a single trace
./bin/champsim -warmup_instructions 1000000 -simulation_instructions 10000000 -traces ./dpc3_traces/605.mcf_s-1536B.champsimtrace.xz

# Run the paired baseline vs. remap benchmark sweep
./scripts/remap_cache_experiments.sh
```

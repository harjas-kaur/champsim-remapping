# ChampSim Remap Study: Empirical Failure Analysis of Dynamic Set Remapping

This repository contains an experimental ChampSim setup evaluating dynamic, table-based cache set remapping at the L2/LLC boundary. The goal was to test whether a lightweight set-redirection heuristic could mitigate set congestion and reduce conflict misses by dynamically remapping hot cache sets into cold sets.

Rather than providing IPC speedups, the experimental sweeps demonstrate that aggressive periodic set remapping induces severe artificial conflict misses, cold-start thrashing, and memory-pipeline stalls. This project serves as a controlled design-space exploration and empirical post-mortem characterizing why coarse set-level redirection fails without line migration or fine-grained associativity decoupling.

---

## Remapping Policy

The remapping mechanism is implemented within the cache model in `src/cache.cc` using tracking structures defined in `inc/cache.h`:

* **Access Profiling:** Sets maintain an `access_count` monitored across fixed instruction intervals.
* **Hot/Cold Classification:** Sets are sorted at interval boundaries, partitioning the top $N\%$ as "hot" and the bottom $N\%$ as "cold."
* **Indirection Table Update:** A redirection lookup array (`remapTable[]`) maps hot set indices directly into cold targets.
* **Address Resolution:** Lookups and allocations intercept set indexing via `get_set()` / `get_remapped_set()`, leaving the original address bits unchanged.

---

## Experimental Setup

Simulations were executed across memory-intensive SPEC CPU workloads using single-core ChampSim configurations:

* **Warmup:** 1,000,000 instructions
* **Detailed Simulation:** 10,000,000 instructions
* **Baseline Geometries:** L2 (1024 sets, 8 ways) / LLC (2048 sets, 16 ways)
* **Sweeps:** L2 sizing (512 to 2048 sets), LLC associativity (16 to 32 ways), and remap aggressiveness thresholds.

---

## Key Findings & IPC Collapse

Unremapped baseline references for the fixed 2048-set, 16-way LLC geometry:

* `445.gobmk-17B`: **0.75618**
* `473.astar-153B`: **0.660347**
* `605.mcf_s-1536B`: **0.170288**

While conservative remapping (10%) yielded minor shifts, increasing remapping aggressiveness caused performance to degrade severely across all geometries:

| Workload Trace | Configuration | LLC Sets / Ways | Cumulative IPC | Observation |
| --- | --- | --- | --- | --- |
| `445.gobmk-17B` | `smaller_l2` (512 sets)

 | 2048 / 16

 | **0.3622**<br> | ~52% IPC drop vs. unremapped baseline |
| `445.gobmk-17B` | `sweep_l2512_llc32`<br> | 2048 / 32

 | **0.3808**<br> | Assoc increase cannot offset remap thrash

 |
| `445.gobmk-17B` | `larger_l2` (2048 sets)

 | 2048 / 16

 | **0.3380**<br> | High DRAM row-miss pressure (74,195)

 |
| `445.gobmk-17B` | `sweep_l22048_llc32`<br> | 2048 / 32

 | **0.3573**<br> | 101k LLC misses; backend starvation

 |
| `473.astar-153B` | `baseline` (1024 sets)

 | 2048 / 16

 | **0.3058**<br> | ~54% IPC drop vs. unremapped baseline |
| `473.astar-153B` | `smaller_l2` (512 sets)

 | 2048 / 16

 | **0.3064**<br> | Heavy L2 miss rate (219k misses)

 |
| `473.astar-153B` | `larger_l2` (2048 sets)

 | 2048 / 16

 | **0.2985**<br> | Severe degradation; 118k LLC misses

 |
| `473.astar-153B` | `larger_llc_assoc`<br> | 2048 / 32

 | **0.3154**<br> | High LLC miss latency (127.8 cycles)

 |

---

## Architectural Root-Cause Analysis

Detailed log analysis reveals three primary structural points of failure in coarse set-remapping:

* **Cold-Start Phase Miss Waves:** When `remapTable[]` updates, valid lines belonging to shifted sets remain stranded in their prior physical sets. This triggers an immediate burst of conflict and cold misses on every interval until the working set refills.
* **The Remapping Congestion Paradox:** Sets are frequently cold due to non-uniform access streams rather than unallocated capacity. Swapping multiple hot set addresses into a small pool of target sets collapses the working set into a fraction of the available ways, inducing thrashing and row-buffer misses in DRAM (over 74k row-buffer misses in `gobmk`).


* **MSHR and Fill Hazards:** When in-flight requests resolve across an epoch update, set targets mismatch between allocation and line insertion. In highly associative runs, this out-of-sync metadata causes fatal fill assertions (`src/cache.cc:1090: void CACHE::fill_cache(...) Assertion 0 failed`).



---

## Repository Structure

* `src/cache.cc` & `inc/cache.h`: Set tracking metadata and remapping logic.
* `scripts/remap_cache_experiments.sh`: Batch execution driver across trace configurations.
* `results_remap_experiments/`: Raw log files, assertion traces, and summary metrics.

---

## Build & Run

```bash
# Build ChampSim binary
make clean
make -j$(nproc)

# Run a sample trace
./bin/champsim -warmup_instructions 1000000 -simulation_instructions 10000000 -traces ./dpc3_traces/445.gobmk-17B.champsimtrace.xz

```
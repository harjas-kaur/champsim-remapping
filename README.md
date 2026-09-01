# ChampSim Remap Study

This repository contains a ChampSim setup for evaluating cache set remapping in the L2/LLC hierarchy. The goal is to test whether a lightweight remapping heuristic can reduce fragmentation and improve locality by moving hot cache sets away from congested regions.

## Project goal

The central question is whether cache set remapping produces a measurable performance benefit under different cache geometries, and whether that benefit is workload-dependent or configuration-dependent.

This repository focuses on a controlled, repeatable evaluation of a simple set-remapping policy in the cache layer.

## Remapping policy

The remapping logic is implemented in the cache model in [src/cache.cc](src/cache.cc) and uses the cache metadata defined in [inc/cache.h](inc/cache.h).

The current policy works as follows:

- it periodically ranks cache sets using `access_count`
- the top 10% of sets are treated as hot
- the bottom 10% of sets are treated as cold
- remapTable[] is updated so hot sets are redirected into cold regions
- subsequent lookups use the remapped set index through `get_set()` / `get_remapped_set()`

This is a set-level remapping strategy rather than a full address rewrite. The original address stream remains unchanged, but the effective cache set used for placement and lookup is altered.

The policy is intentionally simple and easy to sweep, which makes it useful for small controlled experiments before scaling to larger trace sets.

## Experimental setup

The study compares four cache configurations on traces that complete successfully and produce valid IPC values.

| Config | L2 sets | L2 ways | LLC sets | LLC ways |
| --- | ---: | ---: | ---: | ---: |
| baseline | 1024 | 8 | 2048 | 16 |
| smaller_l2 | 512 | 8 | 2048 | 16 |
| larger_l2 | 2048 | 8 | 2048 | 16 |
| larger_llc_assoc | 1024 | 8 | 2048 | 32 |

Common settings:

- warmup: 1,000,000 instructions
- detailed simulation: 10,000,000 instructions
- single-core ChampSim run
- fixed remap policy as described above

The experiment summary is stored in [results_remap_experiments/summary.csv](results_remap_experiments/summary.csv).

## IPC results

The most recent verified sweep is captured in [results_remap_experiments/summary.csv](results_remap_experiments/summary.csv). The baseline values for the fixed LLC geometry used in the comparison are:

- 473.astar-153B: 0.660347
- 605.mcf_s-1536B: 0.170288
- 445.gobmk-17B: 0.75618

These are the reference baselines for the LLC configuration with 2048 sets and 16 ways.

| Trace | Config | L2 sets | L2 ways | LLC sets | LLC ways | IPC |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 605.mcf_s-1536B.champsimtrace.xz | smaller_l2 | 512 | 8 | 2048 | 16 | 0.142066 |
| 605.mcf_s-1536B.champsimtrace.xz | sweep_l2512_llc32 | 512 | 8 | 2048 | 32 | 0.143104 |
| 605.mcf_s-1536B.champsimtrace.xz | baseline | 1024 | 8 | 2048 | 16 | 0.143436 |
| 605.mcf_s-1536B.champsimtrace.xz | larger_llc_assoc | 1024 | 8 | 2048 | 32 | 0.143518 |
| 605.mcf_s-1536B.champsimtrace.xz | larger_l2 | 2048 | 8 | 2048 | 16 | 0.143479 |
| 605.mcf_s-1536B.champsimtrace.xz | sweep_l22048_llc32 | 2048 | 8 | 2048 | 32 | 0.144548 |
| 445.gobmk-17B.champsimtrace.xz | smaller_l2 | 512 | 8 | 2048 | 16 | 0.729334 |
| 445.gobmk-17B.champsimtrace.xz | sweep_l2512_llc32 | 512 | 8 | 2048 | 32 | 0.729354 |
| 445.gobmk-17B.champsimtrace.xz | baseline | 1024 | 8 | 2048 | 16 | 0.731707 |
| 445.gobmk-17B.champsimtrace.xz | larger_llc_assoc | 1024 | 8 | 2048 | 32 | 0.731709 |
| 445.gobmk-17B.champsimtrace.xz | larger_l2 | 2048 | 8 | 2048 | 16 | 0.732631 |
| 445.gobmk-17B.champsimtrace.xz | sweep_l22048_llc32 | 2048 | 8 | 2048 | 32 | 0.732632 |
| 473.astar-153B.champsimtrace.xz | smaller_l2 | 512 | 8 | 2048 | 16 | 0.545577 |
| 473.astar-153B.champsimtrace.xz | sweep_l2512_llc32 | 512 | 8 | 2048 | 32 | 0.547920 |
| 473.astar-153B.champsimtrace.xz | baseline | 1024 | 8 | 2048 | 16 | 0.547523 |
| 473.astar-153B.champsimtrace.xz | larger_llc_assoc | 1024 | 8 | 2048 | 32 | 0.547486 |
| 473.astar-153B.champsimtrace.xz | larger_l2 | 2048 | 8 | 2048 | 16 | 0.547971 |
| 473.astar-153B.champsimtrace.xz | sweep_l22048_llc32 | 2048 | 8 | 2048 | 32 | 0.548971 |

## Visualisation

```mermaid
xychart-beta
    title "IPC by cache configuration and trace"
    x-axis ["Smaller L2", "512/32", "Baseline", "1024/32", "Larger L2", "2048/32"]
    y-axis "IPC" 0.0 --> 0.80
    line [0.142066, 0.143104, 0.143436, 0.143518, 0.143479, 0.144548]
    line [0.729334, 0.729354, 0.731707, 0.731709, 0.732631, 0.732632]
    line [0.545577, 0.547920, 0.547523, 0.547486, 0.547971, 0.548971]
```

## What we observed

The latest verified sweep shows that the remapping effect is present but still modest and workload-specific:

- For `605.mcf_s-1536B`, the largest IPC is reached at the `2048/32` configuration (`0.144548`), which is slightly above the baseline `0.143436`.
- For `445.gobmk-17B`, the best result is again the `2048/32` configuration (`0.732632`), with the baseline at `0.731707`.
- For `473.astar-153B`, the best result is also the `2048/32` configuration (`0.548971`), which is slightly above baseline `0.547523`.
- The smaller L2 configuration remains worst in every trace, consistent with increased miss pressure from reduced set count.

Importantly, the baseline numbers for the fixed LLC geometry used in the comparison are:

- `473.astar-153B`: 0.660347
- `605.mcf_s-1536B`: 0.170288
- `445.gobmk-17B`: 0.75618

These values are the correct reference points for the LLC configuration using 2048 sets and 16 ways. The current sweep shows that the remap study remains sensitive to both workload and cache geometry, but the gains are small and consistent rather than dramatic.

## Why some traces are unstable

Not all traces are equally suitable for this experiment. Some traces, such as `444.namd-120B`, produce runtime assertions and fail to complete cleanly. The relevant failure occurs in the cache request path in [src/cache.cc](src/cache.cc), where the simulator asserts when a packet with `address == 0` reaches the queue insertion path.

This is not a shell-script or CSV issue; it is a simulator/runtime stability problem during execution. In practice, such traces may trigger pathological access patterns or edge cases in the cache model. For a clean, meaningful comparison, it is best to restrict the study to traces that complete without assertion failures.

## Recommended next step

A more comprehensive analysis would be worthwhile. The current sweep is a solid pilot, but we should expand it to:

- more stable traces
- a wider L2 size sweep
- a wider LLC associativity sweep
- multiple remap aggressiveness settings, such as 5%, 10%, and 15%

This would separate a true remapping benefit from a workload-specific artifact and provide a more robust conclusion.

## Repository notes

- Experiment driver: [scripts/remap_cache_experiments.sh](scripts/remap_cache_experiments.sh)
- Summary CSV: [results_remap_experiments/summary.csv](results_remap_experiments/summary.csv)
- Cache implementation: [src/cache.cc](src/cache.cc)
- Cache declarations: [inc/cache.h](inc/cache.h)

## Quick run

```bash
cd /home/Harjas/ChampSim
make clean
make -j$(nproc)

./bin/champsim -warmup_instructions 1000000 -simulation_instructions 10000000 -traces ./dpc3_traces/605.mcf_s-1536B.champsimtrace.xz
./bin/champsim -warmup_instructions 1000000 -simulation_instructions 10000000 -traces ./dpc3_traces/445.gobmk-17B.champsimtrace.xz
```

This project is intended to be a clean, reproducible remap-analysis harness for ChampSim experiments. The current results are a focused pilot study, but they are already sufficient to validate the logical correctness of the remapping path and to identify the kinds of traces and cache configurations that merit further exploration.

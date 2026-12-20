# glorp Blueprint — 8,707 WebAssembly Workloads

The [workload registry](workloads.jsonl) lists every standalone project. The [toolchain notes](docs/TOOLCHAINS.md) record producer pins and core ABI adaptations.

## Expansion checkpoint

| Wasm tier | Original | Current | Still needed to double | Still needed for 3,458 |
|---|---:|---:|---:|---:|
| 1.0 | 1,646 | 3,098 | 194 | 360 |
| 2.0 | 1,191 | 2,382 | 0 | 1,076 |
| 3.0 | 1,729 | 3,227 | 231 | 231 |

The [expansion inventory](scripts/tier-expansion-inventory.mjs) reports additions, fixture identities, complexity and the gap against the original language mix.

## Tier & Complexity Distribution

| Tier | Wasm Spec | Total | Lightweight | Medium | Heavy | Mega | Other |
|---|---|---:|---:|---:|---:|---:|---:|
| `v1/` | Wasm 1.0 | 3,098 | 435 | 2192 | 317 | 76 | 78 |
| `v2/` | Wasm 2.0 | 2,382 | 369 | 1554 | 316 | 96 | 47 |
| `v3/` | Wasm 3.0 | 3,227 | 407 | 2001 | 588 | 191 | 40 |

Other includes legacy complexity labels and entries without a complexity field.

## Backend Families

`backend_family` identifies the primary producer. `backend_kind` records the compilation path and `intermediate_representation` names the main IR. Nim goes through C and Clang. A separately compiled WAT adapter is listed in `additional_backend_families` wherever it contributes executable Wasm. The table counts each module once.

| Backend family | Kind | v1 | v2 | v3 | Total |
|---|---|---:|---:|---:|---:|
| `binaryen-asc` | binaryen | 198 | 107 | 48 | 353 |
| `dart2wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `grain-binaryen` | binaryen | 97 | 96 | 99 | 292 |
| `kotlin-wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `lfortran-wasm` | direct | 101 | 0 | 0 | 101 |
| `llvm-c3c` | llvm | 193 | 176 | 117 | 486 |
| `llvm-clang` | llvm, transpiled | 583 | 480 | 881 | 1944 |
| `llvm-ldc` | llvm | 237 | 177 | 279 | 693 |
| `llvm-odin` | llvm | 196 | 158 | 0 | 354 |
| `llvm-rustc` | llvm | 199 | 147 | 267 | 613 |
| `llvm-tinygo` | llvm | 198 | 153 | 0 | 351 |
| `llvm-zig` | llvm | 258 | 177 | 364 | 799 |
| `lys-native` | direct | 101 | 0 | 0 | 101 |
| `moonbit-native` | direct | 108 | 184 | 387 | 679 |
| `motoko-moc` | direct | 0 | 99 | 100 | 199 |
| `onyx-native` | direct | 101 | 0 | 0 | 101 |
| `porffor-native` | direct | 0 | 97 | 100 | 197 |
| `teavm-wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `teavm-wasm-linear` | direct | 99 | 99 | 0 | 198 |
| `virgil-v3c` | direct | 101 | 0 | 0 | 101 |
| `vivi-native` | direct | 101 | 0 | 0 | 101 |
| `wa-native` | direct | 0 | 101 | 0 | 101 |
| `wado-native` | direct | 0 | 0 | 101 | 101 |
| `walt-native` | direct | 101 | 0 | 0 | 101 |
| `wasm_of_ocaml` | direct | 0 | 0 | 101 | 101 |
| `wat-handcrafted` | handcrafted | 22 | 30 | 80 | 132 |
| `webbs-native` | direct | 101 | 0 | 0 | 101 |
| `wx-native` | direct | 3 | 101 | 0 | 104 |

## Runtime Models and Provenance

Runtime models describe the emitted storage types. Modules with both GC objects and linear memory use `wasm-gc+linear-memory`. An upstream library attribution can describe the main algorithm or a linked supporting routine. Cross-compiler and stress labels describe the fixture’s purpose and can coexist with a separate upstream attribution.

| Runtime model | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `linear-memory` | 3097 | 2380 | 2239 | 7716 |
| `no-managed-storage` | 1 | 2 | 1 | 4 |
| `wasm-gc` | 0 | 0 | 571 | 571 |
| `wasm-gc+linear-memory` | 0 | 0 | 416 | 416 |

| Provenance | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| upstream-library | 270 | 321 | 1012 | 1603 |
| derived-benchmark | 944 | 1035 | 826 | 2805 |
| cross-compiler | 1882 | 1024 | 1387 | 4293 |
| adversarial-stress | 2 | 2 | 2 | 6 |

## Cross-Compiler Groups

Every port uses the same deterministic fixture and a checksum computed independently by the [Python reference models](scripts/cross-compiler/reference.py). The [reference check](scripts/cross-compiler/check.mjs) compares those values with every group declaration. The regular verifier checks the actual binaries with V8 and Wasmtime.

| Group | Fixture | Backends | Ports | Expected i32 |
|---|---|---:|---:|---:|
| `antenna-beam-calibration` | Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks. | 27 | 40 | 15206869 |
| `archive-tape-restore-coalescing` | Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads. | 22 | 30 | 10772289 |
| `assembly-expression-parser` | Parses nested assembly expressions into checked material costs, leaf counts and component depth. | 26 | 39 | 3211197 |
| `associative-cache-writeback` | Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU. | 27 | 48 | 9830096 |
| `audio-polyphase-decimation` | Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter. | 27 | 40 | 13569174 |
| `cache-invalidation-fixed-point` | Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs. | 27 | 50 | 3275427 |
| `catalog-cooccurrence-ranking` | Builds an item co-occurrence index for basket data and selects top related items for each stocked product. | 27 | 48 | 7939976 |
| `catalog-heavy-hitters` | Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass. | 27 | 42 | 12773682 |
| `cluster-centroid-refinement` | Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling. | 27 | 42 | 537598 |
| `column-patched-bitpacking` | Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions. | 26 | 38 | 1643518 |
| `columnar-run-merge` | Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets. | 27 | 40 | 1824725 |
| `constraint-color-batching` | Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring. | 27 | 48 | 7956996 |
| `coverage-distance-transform` | Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes. | 27 | 40 | 7554899 |
| `crew-skill-cover` | Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming. | 27 | 40 | 11751598 |
| `decision-forest-inference` | Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation. | 27 | 42 | 3865810 |
| `dependency-cycle-index` | Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose. | 27 | 40 | 380323 |
| `device-bin-assignment` | Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials. | 27 | 40 | 15598919 |
| `distribution-meter-window-rollup` | Reduces metered charging sessions into district tariff ledgers and reports interval deltas. | 27 | 50 | 2572803 |
| `document-edit-path` | Weighted edit distance and edit-script reconstruction for document revisions. | 26 | 37 | 594885 |
| `document-suffix-index` | Builds a suffix automaton for symbolized document blocks and checks streaming substring membership. | 27 | 48 | 2150609 |
| `document-window-keyword-cover` | Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates. | 27 | 47 | 4768113 |
| `elevation-water-retention` | Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood. | 27 | 40 | 4920025 |
| `exchange-call-auction` | Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking. | 24 | 40 | 9957666 |
| `fabric-spanning-tree` | Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets. | 27 | 48 | 1332114 |
| `facility-skyline-envelope` | Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset. | 27 | 40 | 4207302 |
| `fare-zone-transfer-clearing` | Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement. | 26 | 45 | 9288410 |
| `fleet-charge-planning` | Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity. | 27 | 40 | 2321287 |
| `floorplan-box-sweep` | Counts intersecting service zones in building plans with bucketed start events and an active box set. | 27 | 48 | 4150921 |
| `font-contour-coverage` | Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling. | 27 | 48 | 14916768 |
| `geofence-union-area` | Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain. | 27 | 48 | 14096111 |
| `heat-exchanger-diffusion` | Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps. | 27 | 40 | 11615468 |
| `image-edge-histogram` | Sobel gradients, non-maximum suppression and orientation histograms. | 27 | 49 | 6271460 |
| `image-row-predictor-selection` | Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines. | 27 | 40 | 2796109 |
| `instrument-exposure-rollup` | Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors. | 27 | 50 | 8963668 |
| `inventory-quantiles` | Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns. | 27 | 48 | 2682620 |
| `inverted-posting-rank-select` | Updates an inverted posting bitmap and answers offset ranks and selected document positions. | 27 | 40 | 2255026 |
| `kinematic-trajectory-resample` | Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes. | 27 | 40 | 5927600 |
| `label-collation-trie` | Builds a counted radix trie for inventory label collation and answers observed-prefix queries. | 27 | 48 | 2232311 |
| `link-graph-rank` | Builds compressed adjacency for eight site crawls and computes fixed-point link rank. | 27 | 48 | 16428596 |
| `mesh-polygon-clip` | Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area. | 27 | 40 | 6307497 |
| `morphological-mask-cleanup` | Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils. | 27 | 40 | 10302093 |
| `multiplex-walsh-spectrum` | Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks. | 27 | 48 | 11760850 |
| `music-voicing-path-selection` | Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement. | 19 | 27 | 8736405 |
| `netlist-ternary-propagation` | Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors. | 27 | 40 | 7424540 |
| `packet-gap-reassembly` | Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking. | 27 | 48 | 11879918 |
| `palette-channel-quantization` | Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color. | 26 | 44 | 2772867 |
| `panorama-seam-carve` | Removes six minimum-energy vertical seams from each of eight grayscale panoramas. | 27 | 40 | 16592726 |
| `paragraph-line-breaking` | Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction. | 27 | 40 | 2600377 |
| `parcel-radix-dispatch` | Stable radix ordering and parcel weight reconciliation across 24 distribution centers. | 27 | 48 | 6929285 |
| `pareto-resource-selection` | Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index. | 27 | 38 | 16728275 |
| `pipe-network-maxflow` | Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting. | 27 | 48 | 8520427 |
| `point-grid-radius-search` | Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds. | 27 | 48 | 11515737 |
| `preemptive-ticket-dispatch` | Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion. | 27 | 42 | 1035902 |
| `print-farm-job-routing` | Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages. | 27 | 47 | 7815621 |
| `query-predicate-rpn` | Interprets signed comparisons and nullable three-valued predicates over batched observation records. | 27 | 38 | 9663694 |
| `radar-training-window-detect` | Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation. | 27 | 40 | 3098276 |
| `rainflow-fatigue` | Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting. | 27 | 48 | 6996821 |
| `render-pass-dependencies` | Resolves render-pass prerequisites into execution order and computes the resource graph critical path. | 27 | 40 | 15220303 |
| `reservoir-spillway-operations` | Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow. | 27 | 45 | 9734386 |
| `road-boundary-hull` | Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points. | 27 | 48 | 7768492 |
| `robot-arm-waypoint-follow` | Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs. | 27 | 38 | 10467829 |
| `robust-camera-offset` | Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement. | 26 | 39 | 6684527 |
| `rolling-median-deglitch` | Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds. | 26 | 45 | 12773132 |
| `rolling-origin-regression` | Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window. | 27 | 40 | 16753724 |
| `room-sweep-allocation` | Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times. | 27 | 48 | 1421701 |
| `route-grid` | Dijkstra routing over a directed cost grid with intermittent blocked roads. | 26 | 38 | 11601025 |
| `route-prefix-longest-match` | Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix. | 27 | 46 | 2083863 |
| `scan-adaptive-threshold` | Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths. | 27 | 40 | 12315165 |
| `scene-aabb-ray-candidates` | Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays. | 26 | 39 | 2501505 |
| `sensor-alarm-hysteresis` | Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers. | 26 | 39 | 8939569 |
| `sensor-viterbi` | Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback. | 27 | 40 | 15284368 |
| `sliding-counting-filter` | Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit. | 27 | 48 | 5077513 |
| `snapshot-merge-reconcile` | Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums. | 27 | 40 | 12336132 |
| `spares-package-planning` | Finds minimum shipping cost across spare-part package types with stock limits and demand bands. | 27 | 40 | 9927376 |
| `sparse-bandwidth-reorder` | Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth. | 27 | 40 | 11774147 |
| `sparse-normal-projection` | Applies sparse normal equations with row weights and regularization to successive reconstruction frames. | 27 | 40 | 4733366 |
| `stream-signatures` | Aho-Corasick matching over symbol streams with inherited suffix matches. | 24 | 41 | 5966995 |
| `subpixel-depth-raster` | Rasterizes projected triangles at pixel centers using integer edges and interpolated depth. | 27 | 40 | 15745267 |
| `supply-bill-materials` | Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets. | 27 | 40 | 4854377 |
| `survey-polyline-decimation` | Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound. | 26 | 39 | 10221755 |
| `telemetry-lzss` | Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches. | 27 | 41 | 6290221 |
| `telemetry-prefix-code` | Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes. | 27 | 48 | 4582700 |
| `telemetry-range-envelope` | Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries. | 27 | 40 | 9866161 |
| `telemetry-rice-coder` | Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples. | 26 | 38 | 13888947 |
| `terrain-components` | Union-find labeling of islands in tiled categorical terrain with per-region bounds. | 26 | 38 | 3652409 |
| `terrain-horizon-energy` | Computes directional terrain shadows and direct solar exposure from integer horizon envelopes. | 27 | 40 | 3743522 |
| `texture-atlas-placement` | Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking. | 27 | 48 | 13267812 |
| `texture-mip-sampler` | Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths. | 27 | 40 | 7263953 |
| `thermal-scan-adaptive-gain` | Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band. | 25 | 37 | 14791227 |
| `tile-haar-denoise` | Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images. | 27 | 40 | 6929992 |
| `tiled-matrix-accumulation` | Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema. | 27 | 48 | 15184663 |
| `time-window-event-join` | Joins observations across timestamp streams with a sliding keyed window and independent value sums. | 27 | 48 | 11740400 |
| `timetable-min-plus` | Computes minimum interchange costs for every pair of stops across commuter timetable snapshots. | 27 | 40 | 3515217 |
| `video-block-motion-search` | Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking. | 27 | 40 | 4096406 |
| `vision-convolution-inference` | Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling. | 27 | 40 | 1540948 |
| `voxel-interior-surface` | Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities. | 27 | 40 | 15014893 |
| `warehouse-hash-join` | Build-side chaining and grouped fact/dimension aggregation with duplicate keys. | 27 | 49 | 15999026 |
| `warehouse-pick-route` | Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt. | 27 | 40 | 1308257 |
| `wayfinding-label-placement` | Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding. | 27 | 49 | 652941 |
| `weighted-calendar` | Stable sort, binary-search predecessor index, DP and optimal job reconstruction. | 27 | 41 | 10363262 |
| `work-stealing-scheduler` | Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement. | 27 | 42 | 12152040 |

## Compiler Stress

- V1 packet dispatch exercises a 192-class branch table, deep structured control flow, cyclic validation and guarded numeric traps.
- V2 signal filtering carries integer, floating-point and SIMD state through multi-value loops. A bounded memory grow is followed by a partially overlapping copy across the old page boundary.
- V3 query execution combines a GC subtype hierarchy, branching casts, indirect and typed-reference tail calls, exception capture and rethrow.
- The generated freight ruleset exercises 10,368 region and service-class clauses with nested region and service branch tables. Its V2 profile computes paired results, and V3 selects a typed quotation function.

## Coverage Audit

`node scripts/coverage-report.mjs --json` reports all static instruction pairs within function bodies, their occurrence counts and their module counts. It also reports encoded function body sizes, instruction counts, nesting, branch-table targets and pairwise feature co-occurrence. Static pair counts describe the binaries. Hotness depends on runtime execution.

## Language Matrix

The table records the workload counts across all tiers. The [expansion inventory](scripts/tier-expansion-inventory.mjs) tracks the original cohort and additions by tier, language, and complexity.

| Language | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| AssemblyScript | 198 | 107 | 48 | 353 |
| C | 250 | 177 | 401 | 828 |
| C++ | 133 | 127 | 261 | 521 |
| C3 | 193 | 176 | 117 | 486 |
| D | 237 | 177 | 279 | 693 |
| Dart | 0 | 0 | 101 | 101 |
| Fortran | 101 | 0 | 0 | 101 |
| Go (TinyGo) | 198 | 153 | 0 | 351 |
| Grain | 97 | 96 | 99 | 292 |
| Java | 99 | 99 | 101 | 299 |
| JavaScript | 0 | 97 | 100 | 197 |
| Kotlin | 0 | 0 | 101 | 101 |
| Lys | 101 | 0 | 0 | 101 |
| MoonBit | 108 | 184 | 387 | 679 |
| Motoko | 0 | 99 | 100 | 199 |
| Nim | 200 | 176 | 219 | 595 |
| OCaml | 0 | 0 | 101 | 101 |
| Odin | 196 | 158 | 0 | 354 |
| Onyx | 101 | 0 | 0 | 101 |
| Rust | 199 | 147 | 267 | 613 |
| Virgil | 101 | 0 | 0 | 101 |
| Vivi | 101 | 0 | 0 | 101 |
| Wa | 0 | 101 | 0 | 101 |
| Wado | 0 | 0 | 101 | 101 |
| Walt | 101 | 0 | 0 | 101 |
| WAT | 22 | 30 | 80 | 132 |
| WebBS | 101 | 0 | 0 | 101 |
| WX | 3 | 101 | 0 | 104 |
| Zig | 258 | 177 | 364 | 799 |

## Category Matrix (33 Domains)

| Category | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `audio` | 48 | 66 | 79 | 193 |
| `bioinformatics` | 34 | 34 | 34 | 102 |
| `compiler-stress` | 2 | 2 | 2 | 6 |
| `compilers` | 35 | 35 | 35 | 105 |
| `compression` | 41 | 62 | 81 | 184 |
| `cross-compiler` | 1882 | 1024 | 1387 | 4293 |
| `crypto` | 35 | 35 | 35 | 105 |
| `databases` | 53 | 73 | 85 | 211 |
| `dataprocessing` | 0 | 0 | 1 | 1 |
| `ecs` | 6 | 0 | 0 | 6 |
| `edge` | 34 | 34 | 34 | 102 |
| `emulators` | 35 | 35 | 35 | 105 |
| `finance` | 44 | 60 | 75 | 179 |
| `fluids` | 45 | 59 | 78 | 182 |
| `gameai` | 34 | 34 | 34 | 102 |
| `geometry` | 43 | 60 | 86 | 189 |
| `graphics2d` | 46 | 62 | 79 | 187 |
| `graphs` | 42 | 48 | 72 | 162 |
| `image` | 49 | 55 | 82 | 186 |
| `indexing` | 42 | 60 | 75 | 177 |
| `linalg` | 46 | 64 | 75 | 185 |
| `ml` | 44 | 49 | 77 | 170 |
| `networking` | 35 | 35 | 35 | 105 |
| `parsing` | 42 | 52 | 76 | 170 |
| `physics` | 47 | 48 | 78 | 173 |
| `rendering3d` | 41 | 41 | 76 | 158 |
| `robotics` | 48 | 42 | 79 | 169 |
| `scientific` | 44 | 37 | 73 | 154 |
| `serialization` | 41 | 40 | 74 | 155 |
| `solvers` | 46 | 34 | 57 | 137 |
| `video` | 47 | 35 | 71 | 153 |
| `vm` | 35 | 35 | 35 | 105 |
| `wasm-runtime` | 32 | 32 | 32 | 96 |

## Real Open-Source Library Integration

Real-world workloads actively compile and link real open-source libraries, crates, and packages rather than hand-rolling every dependency:
- **C / C++ (`vendor/` + `shared/wasm_shim/`)**: 39 pinned permissive-licensed OSS libraries (`sqlite3`, `zstd`, `brotli`, `zlib`, `libdeflate`, `lz4`, `miniz`, `bzip2`, `snappy`, `heatshrink`, `lua`, `quickjs-ng`, `wren`, `cJSON`, `yyjson`, `simdjson`, `cmark`, `md4c`, `pugixml`, `tinyxml2`, `mpack`, `tomlc99`, `stb`, `lodepng`, `qoi`, `dr_libs`, `kissfft`, `monocypher`, `BLAKE3`, `xxHash`, `tiny-AES-c`, `libtommath`, `earcut.hpp`, `meshoptimizer`, `tinyexpr`, `picohttpparser`, `tiny-regex-c`, `CRoaring`, `kissat`) with full licenses in `LICENSES/` and credits in `NOTICE`.
- **Rust (`Cargo.toml` + `Cargo.lock`)**: Real crates from crates.io (`serde_json`, `flate2`, `miniz_oxide`, `lz4_flex`, `ruzstd`, `brotli`, `snap`, `sha2`, `sha3`, `blake2`, `blake3`, `chacha20poly1305`, `aes-gcm`, `ed25519-dalek`, `x25519-dalek`, `nalgebra`, `glam`, `rustfft`, `petgraph`, `pathfinding`, `roaring`, `pulldown-cmark`, `regex-lite`, `nom`, `csv`, `toml`, `quick-xml`, `roxmltree`, `qoi`, `png`, `tiny-skia`, `ttf-parser`, `lyon_tessellation`, `num-bigint`, `rand_chacha`, `wasmparser`, `sqlparser`, `varisat`, etc.).
- **Go / TinyGo (`go.mod`)**: Go standard library packages (`compress/flate`, `compress/gzip`, `compress/lzw`, `crypto/sha256`, `crypto/sha512`, `crypto/aes`, `encoding/json`, `encoding/xml`, `encoding/csv`, `encoding/asn1`, `math/big`, `regexp`, `container/heap`, `net/url`, `html`, `image/png`) + Go OSS modules.
- **Zig (`build.zig`)**: Zig standard library (`std.compress`, `std.crypto`, `std.json`, `std.hash`, `std.math.big`, `std.sort`, `std.Treap`, `std.PriorityQueue`) targeting both `wasm32` and `wasm64`.
- **MoonBit (`moon.mod`)**: `moonbitlang/core` immutable & mutable collections, JSON, BigInt, Buffer, Deque, PriorityQueue targeting both `wasm` (v2) and `wasm-gc` (v3).

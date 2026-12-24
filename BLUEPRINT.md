# glorp Blueprint — 14,703 WebAssembly Workloads

The [workload registry](workloads.jsonl) lists every standalone project. The [toolchain notes](docs/TOOLCHAINS.md) record producer pins and core ABI adaptations.

## Published 10,374-workload checkpoint

| Wasm tier | Original | Checkpoint | Still needed to double | Still needed for 3,458 |
|---|---:|---:|---:|---:|
| 1.0 | 1,646 | 3,458 | 0 | 0 |
| 2.0 | 1,191 | 3,458 | 0 | 0 |
| 3.0 | 1,729 | 3,458 | 0 | 0 |

The [expansion inventory](scripts/tier-expansion-inventory.mjs) reports additions, fixture identities and complexity. Use `--baseline 0531a072b7e30bca6a6c034e005cfead71f88bcd --no-tier-cap` to track additions relative to the published checkpoint.

The producer portfolios use that checkpoint's rounded mean of 157 workloads per qualifying Wasm 1.0 or 2.0 profile and 182 per qualifying Wasm 3.0 profile. The means give approximate sizing targets for distinct workloads.

| Producer | Wasm tier | Admitted | Below rounded mean |
|---|---|---:|---:|
| Stock Go | 1.0 | 157 | 0 |
| Stock Go | 2.0 | 157 | 0 |
| V | 1.0 | 157 | 0 |
| V | 2.0 | 157 | 0 |
| Scala.js | 3.0 | 184 | 0 |
| Swift | 1.0 | 163 | 0 |
| Swift | 2.0 | 155 | 2 |
| Swift | 3.0 | 180 | 2 |
| Free Pascal | 1.0 | 163 | 0 |
| Free Pascal | 2.0 | 162 | 0 |
| GHC | 2.0 | 158 | 0 |
| Wasocaml | 3.0 | 179 | 3 |
| Guile Hoot | 3.0 | 182 | 0 |
| J2Wasm | 3.0 | 182 | 0 |
| .NET Mono AOT | 1.0 | 162 | 0 |
| .NET Mono AOT | 2.0 | 162 | 0 |
| js2 (js2wasm) | 3.0 | 198 | 0 |
| jz | 1.0 | 158 | 0 |
| jz | 2.0 | 157 | 0 |
| jz | 3.0 | 198 | 0 |
| Waspy | 1.0 | 158 | 0 |
| Waspy | 2.0 | 163 | 0 |
| Zig self-hosted | 1.0 | 158 | 0 |
| Zig self-hosted | 2.0 | 163 | 0 |
| Roc dev | 1.0 | 158 | 0 |
| c4wa | 1.0 | 158 | 0 |

## Tier & Complexity Distribution

| Tier | Wasm Spec | Total | Lightweight | Medium | Heavy | Mega | Other |
|---|---|---:|---:|---:|---:|---:|---:|
| `v1/` | Wasm 1.0 | 5,050 | 673 | 3776 | 480 | 116 | 5 |
| `v2/` | Wasm 2.0 | 4,892 | 601 | 3501 | 586 | 162 | 42 |
| `v3/` | Wasm 3.0 | 4,761 | 461 | 3345 | 701 | 212 | 42 |

Other includes legacy complexity labels and entries without a complexity field.

## Backend Families

`backend_family` identifies the primary producer. `backend_kind` records the compilation path and `intermediate_representation` names the main IR. Nim goes through C and Clang. A separately compiled WAT adapter is listed in `additional_backend_families` wherever it contributes executable Wasm. The table counts each module once.

| Backend family | Kind | v1 | v2 | v3 | Total |
|---|---|---:|---:|---:|---:|
| `binaryen-asc` | binaryen | 216 | 178 | 48 | 442 |
| `c4wa-native` | direct | 158 | 0 | 0 | 158 |
| `dart2wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `fpc-native` | direct | 163 | 162 | 0 | 325 |
| `ghc-native` | direct | 0 | 158 | 0 | 158 |
| `go-gc` | direct | 157 | 157 | 0 | 314 |
| `grain-binaryen` | binaryen | 109 | 108 | 99 | 316 |
| `hoot-wasmgc` | direct | 0 | 0 | 182 | 182 |
| `j2wasm-gc` | direct | 0 | 0 | 182 | 182 |
| `js2-wasmgc` | direct | 0 | 0 | 198 | 198 |
| `jz-native` | direct | 158 | 157 | 198 | 513 |
| `kotlin-wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `lfortran-wasm` | direct | 115 | 0 | 0 | 115 |
| `llvm-c3c` | llvm | 223 | 236 | 154 | 613 |
| `llvm-clang` | llvm, transpiled | 605 | 611 | 936 | 2152 |
| `llvm-ldc` | llvm | 257 | 281 | 303 | 841 |
| `llvm-odin` | llvm | 263 | 237 | 0 | 500 |
| `llvm-rustc` | llvm | 220 | 198 | 293 | 711 |
| `llvm-swift` | llvm | 163 | 155 | 180 | 498 |
| `llvm-tinygo` | llvm | 251 | 208 | 0 | 459 |
| `llvm-zig` | llvm | 263 | 281 | 364 | 908 |
| `lys-native` | direct | 115 | 64 | 0 | 179 |
| `mono-aot-wasm` | llvm | 162 | 162 | 0 | 324 |
| `moonbit-native` | direct | 123 | 281 | 387 | 791 |
| `motoko-moc` | direct | 0 | 99 | 100 | 199 |
| `onyx-native` | direct | 115 | 64 | 0 | 179 |
| `porffor-native` | direct | 0 | 110 | 100 | 210 |
| `roc-dev` | direct | 158 | 0 | 0 | 158 |
| `scalajs-wasm-gc` | direct | 0 | 0 | 184 | 184 |
| `teavm-wasm-gc` | direct | 0 | 0 | 101 | 101 |
| `teavm-wasm-linear` | direct | 113 | 113 | 0 | 226 |
| `v-native` | direct | 157 | 157 | 0 | 314 |
| `virgil-v3c` | direct | 115 | 0 | 89 | 204 |
| `vivi-native` | direct | 101 | 0 | 0 | 101 |
| `wa-native` | direct | 0 | 115 | 0 | 115 |
| `wado-native` | direct | 0 | 0 | 101 | 101 |
| `walt-native` | direct | 115 | 65 | 0 | 180 |
| `wasm_of_ocaml` | direct | 0 | 0 | 101 | 101 |
| `wasocaml-native` | direct | 0 | 0 | 179 | 179 |
| `waspy-native` | direct | 158 | 163 | 0 | 321 |
| `wat-handcrafted` | handcrafted | 22 | 31 | 80 | 133 |
| `webbs-native` | direct | 114 | 63 | 0 | 177 |
| `wx-native` | direct | 3 | 115 | 0 | 118 |
| `zig-native` | direct | 158 | 163 | 0 | 321 |

## Runtime Models and Provenance

Runtime models describe the emitted storage types. Modules with both GC objects and linear memory use `wasm-gc+linear-memory`. An upstream library attribution can describe the main algorithm or a linked supporting routine. Cross-compiler and stress labels describe the fixture’s purpose and can coexist with a separate upstream attribution.

| Runtime model | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `linear-memory` | 5045 | 4886 | 2755 | 12686 |
| `no-managed-storage` | 5 | 6 | 5 | 16 |
| `wasm-gc` | 0 | 0 | 1585 | 1585 |
| `wasm-gc+linear-memory` | 0 | 0 | 416 | 416 |

| Provenance | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| adversarial-stress | 2 | 2 | 2 | 6 |
| cross-compiler | 2811 | 2585 | 2714 | 8110 |
| derived-benchmark | 1932 | 1824 | 983 | 4739 |
| upstream-library | 305 | 481 | 1062 | 1848 |

## Cross-Compiler Groups

Every port uses the same deterministic fixture and a checksum computed independently by the [Python reference models](scripts/cross-compiler/reference.py). The [reference check](scripts/cross-compiler/check.mjs) compares those values with every group declaration. The regular verifier checks the actual binaries with V8 and Wasmtime. Operational groups use the source-level Python references registered in [operational-references.json](scripts/cross-compiler/operational-references.json). Their ports retain application categories such as networking and audio.

| Group | Fixture | Backends | Ports | Expected i32 |
|---|---|---:|---:|---:|
| `airfield-baggage-carousel-batching` | Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange. | 32 | 50 | 4957920 |
| `alpha-tile-compositor` | Composites clipped translucent views into a tile with rounded integer alpha blending. | 10 | 16 | 5638315 |
| `antenna-beam-calibration` | Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks. | 39 | 68 | 15206869 |
| `archive-tape-restore-coalescing` | Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads. | 33 | 51 | 10772289 |
| `ascii85-page-encoding` | Encodes drawing streams as ASCII85, including zero-group compression and incomplete final words. | 8 | 12 | 4468526 |
| `assembly-expression-parser` | Parses nested assembly expressions into checked material costs, leaf counts and component depth. | 38 | 58 | 3211197 |
| `associative-cache-writeback` | Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU. | 38 | 73 | 9830096 |
| `audio-polyphase-decimation` | Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter. | 39 | 67 | 13569174 |
| `audio-sidechain-control` | Compresses sampled audio with a sidechain detector and separate attack and release weights. | 10 | 16 | 6280277 |
| `bilinear-calibration` | Interpolates actuator corrections from temperature and effort calibration grids. | 10 | 16 | 6919955 |
| `bitemporal-ledger-query` | Retrieves account balances as of independently chosen effective and publication dates using indexed version histories. | 9 | 14 | 15972572 |
| `block-max-document-retrieval` | Evaluates ranked document queries with per-block score bounds and stable top-k ties. | 7 | 10 | 7104202 |
| `bmp-indexed-scan` | Decodes palette-indexed BMP scanlines with stride padding and both row orientations. | 8 | 12 | 1615237 |
| `boosted-histogram-stumps` | Trains an additive regression model by histogramming feature bins and fitting regularized decision stumps. | 10 | 16 | 13826997 |
| `bounded-clock-cache` | Runs a write-back page cache with a rotating second-chance eviction policy. | 10 | 16 | 9027347 |
| `burrows-wheeler-block-transform` | Sorts cyclic block rotations with prefix doubling, then emits a reversible Burrows-Wheeler block representation. | 7 | 10 | 15565669 |
| `bytecode-dominance-frontier` | Builds dominators and dominance frontiers for branching bytecode control-flow graphs. | 7 | 10 | 5736308 |
| `cache-invalidation-fixed-point` | Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs. | 39 | 71 | 3275427 |
| `caption-widow-pagination` | Paginates laid-out paragraphs while enforcing minimum lines above and below page breaks. | 10 | 15 | 8940143 |
| `catalog-cooccurrence-ranking` | Builds an item co-occurrence index for basket data and selects top related items for each stocked product. | 39 | 73 | 7939976 |
| `catalog-heavy-hitters` | Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass. | 38 | 64 | 12773682 |
| `clock-drift-unwrap` | Reconstructs wrapped device clocks under skipped beacons and compares measured drift with elapsed host time. | 10 | 16 | 5072627 |
| `cluster-centroid-refinement` | Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling. | 38 | 65 | 537598 |
| `coldchain-depot` | Allocates cooling, models spoilage and rotates 1,344 perishable inventory lots across 24 depots. | 10 | 16 | 16766765 |
| `column-patched-bitpacking` | Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions. | 37 | 55 | 1643518 |
| `columnar-run-merge` | Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets. | 39 | 63 | 1824725 |
| `connection-scan-journeys` | Finds earliest transport journeys from ordered ride connections with station-specific transfer delays. | 8 | 12 | 8602352 |
| `constellation-demodulator` | Compensates 16-QAM pilot offsets and classifies received symbols by nearest constellation point. | 10 | 16 | 11574698 |
| `constraint-color-batching` | Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring. | 39 | 73 | 7956996 |
| `courier-depot-shift-gating` | Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits. | 32 | 50 | 4299492 |
| `coverage-distance-transform` | Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes. | 39 | 59 | 7554899 |
| `crew-skill-cover` | Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming. | 39 | 73 | 11751598 |
| `csr-sparse-matrix-product` | Computes the sparse product of two CSR matrices by accumulating, sorting, and compacting each row. | 7 | 10 | 3626449 |
| `cusum-drift-detector` | Detects sustained instrument drift with two-sided cumulative sums and a report holdoff. | 9 | 15 | 9122958 |
| `deadline-radio` | Schedules time-sliced radio transmissions by deadline, accounting for missed frames and preemptions. | 10 | 15 | 1638851 |
| `decision-forest-inference` | Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation. | 39 | 67 | 3865810 |
| `deficit-round-robin-egress` | Schedules packet bursts with carried service credits, link capacity, and per-class deadlines. | 7 | 10 | 6602282 |
| `dependency-cycle-index` | Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose. | 39 | 69 | 380323 |
| `detection-box-suppression` | Suppresses overlapping detection boxes by confidence and intersection-over-union. | 10 | 16 | 6897755 |
| `device-bin-assignment` | Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials. | 39 | 59 | 15598919 |
| `distance-stereo-reproject` | Reconstructs stereo depth by filling bounded scanline gaps and reprojecting valid measurements. | 10 | 16 | 1167894 |
| `distribution-meter-window-rollup` | Reduces metered charging sessions into district tariff ledgers and reports interval deltas. | 39 | 75 | 2572803 |
| `district-hot-water-recirculation` | Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal. | 32 | 48 | 15311272 |
| `document-edit-path` | Weighted edit distance and edit-script reconstruction for document revisions. | 38 | 56 | 594885 |
| `document-suffix-index` | Builds a suffix automaton for symbolized document blocks and checks streaming substring membership. | 39 | 71 | 2150609 |
| `document-window-keyword-cover` | Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates. | 39 | 72 | 4768113 |
| `duplex-imposition` | Imposes multi-signature booklets for duplex printing with blank padding and binding orientation. | 10 | 15 | 4869997 |
| `elevation-water-retention` | Computes fill levels and stormwater storage for tiled terrain with a boundary-seeded priority flood. | 39 | 59 | 4920025 |
| `elevator-bank-directional-dispatch` | Assigns pickup calls across an elevator bank using route direction, car readiness and empty-travel costs. | 24 | 37 | 8204156 |
| `exchange-call-auction` | Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking. | 36 | 66 | 9957666 |
| `expiring-range-leases` | Grants, renews, and revokes nonoverlapping resource leases through a timer wheel. | 7 | 10 | 1941321 |
| `fabric-spanning-tree` | Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets. | 39 | 73 | 1332114 |
| `facility-skyline-envelope` | Extracts an industrial floor obstruction skyline using linked interval events and a bounded height multiset. | 39 | 59 | 4207302 |
| `factory-workcell` | Processes shared work orders, thermal limits and defect rework across 1,024 machines. | 10 | 16 | 15165386 |
| `fare-zone-transfer-clearing` | Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement. | 37 | 68 | 9288410 |
| `fenwick-latency-quantiles` | Maintains exact rolling latency ranks with a Fenwick tree and an evicting sample ring. | 4 | 7 | 5423867 |
| `first-fit-sector-allocation` | Allocates first-fit contiguous sectors for resized and deleted records on a bounded storage volume. | 10 | 16 | 14245480 |
| `fleet-charge-planning` | Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity. | 38 | 59 | 2321287 |
| `floorplan-box-sweep` | Counts intersecting service zones in building plans with bucketed start events and an active box set. | 39 | 72 | 4150921 |
| `font-contour-coverage` | Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling. | 39 | 73 | 14916768 |
| `freight-yard` | ECS freight dispatch, fuel management and inspection for 3,072 entities over 72 ticks. | 10 | 16 | 786202 |
| `gate-local-time-resolve` | Resolves gate booking slots through daylight-saving gaps and repeated local clock minutes. | 10 | 15 | 3089187 |
| `geofence-union-area` | Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain. | 39 | 73 | 14096111 |
| `graph-prereq-reduction` | Removes redundant workflow prerequisites while preserving reachability through a dependency DAG. | 10 | 14 | 1119940 |
| `grayscale-top-hat-opening` | Uses separable window extrema to isolate bright features from a varying grayscale background. | 7 | 10 | 11951679 |
| `greenhouse-window-shading` | Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels. | 32 | 48 | 5353197 |
| `heat-exchanger-diffusion` | Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps. | 39 | 73 | 11615468 |
| `http-range-coalesce` | Normalizes bounded and suffix byte ranges and coalesces overlapping ranges for a response plan. | 10 | 16 | 14804276 |
| `ice-rink-compressor-defrost` | Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits. | 31 | 46 | 8035738 |
| `image-edge-histogram` | Sobel gradients, non-maximum suppression and orientation histograms. | 38 | 71 | 6271460 |
| `image-row-predictor-selection` | Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines. | 38 | 59 | 2796109 |
| `instrument-exposure-rollup` | Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors. | 39 | 73 | 8963668 |
| `inventory-quantiles` | Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns. | 39 | 72 | 2682620 |
| `inverted-posting-rank-select` | Updates an inverted posting bitmap and answers offset ranks and selected document positions. | 37 | 56 | 2255026 |
| `journal-checkpoint-replay` | Replays and reverses a transaction journal to answer sparse account queries at historical checkpoints. | 10 | 16 | 6237245 |
| `kinematic-trajectory-resample` | Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes. | 38 | 67 | 5927600 |
| `label-collation-trie` | Builds a counted radix trie for inventory label collation and answers observed-prefix queries. | 39 | 71 | 2232311 |
| `layered-rod-implicit-diffusion` | Solves a transient layered heat-conduction problem using a pre-factored tridiagonal implicit operator. | 7 | 10 | 9390913 |
| `lead-time-reorder` | Forecasts per-part demand and schedules carton-sized replenishment orders with variable delivery lead times. | 10 | 16 | 10512257 |
| `lifting-wavelet-image-denoise` | Applies integer 5/3 lifting to image tiles, thresholds detail coefficients, and reconstructs the image. | 6 | 9 | 12399985 |
| `link-graph-rank` | Builds compressed adjacency for eight site crawls and computes fixed-point link rank. | 39 | 72 | 16428596 |
| `lot-expiry-dispatch` | Dispatches lots of perishable inventory by nearest expiry and reconciles spoilage and unfilled orders. | 10 | 16 | 6569794 |
| `lsm-range-tombstone-compaction` | Compacts point versions and overlapping range tombstones into a visible sorted key index. | 8 | 12 | 3898605 |
| `marching-squares-contour-lines` | Extracts ordered contour segments from a gridded height field with explicit saddle resolution. | 7 | 11 | 16314862 |
| `mesh-polygon-clip` | Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area. | 39 | 72 | 6307497 |
| `microgrid-dispatch` | Distributed microgrid dispatch with critical-load priority, intermittent generation and battery storage on 32 buses. | 10 | 16 | 13331689 |
| `midi-note-lifecycle` | Decodes standard MIDI tracks with variable-length deltas and running status to measure note lifetimes and polyphony. | 8 | 12 | 15308010 |
| `minimax-marker-watershed` | Segments a raster into catchment regions by marker-directed minimax flooding and counts region boundaries. | 7 | 10 | 4893575 |
| `monotone-meter-fit` | Fits ordered calibration measurements with weighted isotonic regression using pool-adjacent-violators. | 10 | 15 | 10565208 |
| `morphological-mask-cleanup` | Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils. | 39 | 73 | 10302093 |
| `multiplex-walsh-spectrum` | Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks. | 38 | 72 | 11760850 |
| `music-voicing-path-selection` | Chooses playable four-part chord voicings with phrase anchors, hand-span limits, and smooth movement. | 28 | 48 | 8736405 |
| `netlist-ternary-propagation` | Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors. | 37 | 56 | 7424540 |
| `orchard-irrigation-timing` | Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention. | 32 | 48 | 12816469 |
| `packbits-raster-row` | Encodes raster scanlines with PackBits literal and repeated packets and validates the decoded rows. | 10 | 16 | 14307030 |
| `packet-gap-reassembly` | Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking. | 39 | 73 | 11879918 |
| `paint-harmonic-repair` | Reconstructs damaged spots in scanned artwork with repeated discrete Laplace updates. | 10 | 16 | 7931242 |
| `palette-channel-quantization` | Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color. | 38 | 69 | 2772867 |
| `panorama-seam-carve` | Removes six minimum-energy vertical seams from each of eight grayscale panoramas. | 38 | 58 | 16592726 |
| `paragraph-line-breaking` | Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction. | 38 | 58 | 2600377 |
| `parcel-radix-dispatch` | Stable radix ordering and parcel weight reconciliation across 24 distribution centers. | 39 | 72 | 6929285 |
| `pareto-resource-selection` | Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index. | 38 | 63 | 16728275 |
| `piano-damper-release-energy` | Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes. | 30 | 46 | 5761707 |
| `pigment-separation-halftone` | Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics. | 32 | 48 | 9278641 |
| `pipe-network-maxflow` | Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting. | 39 | 72 | 8520427 |
| `point-grid-radius-search` | Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds. | 39 | 72 | 11515737 |
| `polygon-mask-scanline` | Fills overlapping concave polygons with an even-odd scanline rasterizer and blends coverage into a luma tile. | 10 | 16 | 16743899 |
| `preemptive-ticket-dispatch` | Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion. | 38 | 66 | 1035902 |
| `print-farm-job-routing` | Routes mixed document batches through a print farm with deadline queues, paper changes and recurring service outages. | 39 | 71 | 7815621 |
| `publisher-serial-pagination-reserve` | Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations. | 32 | 48 | 130242 |
| `quadtree-dirty-tile` | Tracks invalidated quadtree ancestors when editing tiles across consecutive frames. | 10 | 16 | 13184415 |
| `query-predicate-rpn` | Interprets signed comparisons and nullable three-valued predicates over batched observation records. | 37 | 55 | 9663694 |
| `radar-training-window-detect` | Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation. | 38 | 59 | 3098276 |
| `railway-siding-block-occupation` | Simulates priority train reservations across ordered track blocks with time based siding release and clearances. | 30 | 46 | 3648755 |
| `rainflow-fatigue` | Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting. | 38 | 72 | 6996821 |
| `rc-grid-transient` | Simulates transient voltages in a resistor-capacitor grid with alternating supply levels. | 9 | 15 | 9469010 |
| `render-pass-dependencies` | Resolves render-pass prerequisites into execution order and computes the resource graph critical path. | 38 | 65 | 15220303 |
| `replay-window` | Classifies stale and replayed datagrams across sixteen channels with 16-bit sequence number wraparound. | 10 | 16 | 6805872 |
| `reservoir-network` | Models staged runoff, evaporation, gate release and overflow for 1,536 connected reservoirs. | 10 | 16 | 15333603 |
| `reservoir-spillway-operations` | Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow. | 38 | 67 | 9734386 |
| `road-boundary-hull` | Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points. | 38 | 72 | 7768492 |
| `robot-arm-waypoint-follow` | Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs. | 38 | 54 | 10467829 |
| `robust-camera-offset` | Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement. | 37 | 57 | 6684527 |
| `robust-slope-calibration` | Calibrates noisy instrument readings by estimating median pairwise slopes and a robust intercept. | 9 | 14 | 12559095 |
| `rolling-median-deglitch` | Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds. | 37 | 69 | 12773132 |
| `rolling-origin-regression` | Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window. | 38 | 58 | 16753724 |
| `room-sweep-allocation` | Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times. | 38 | 71 | 1421701 |
| `rotating-magazine-tool-wear` | Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement. | 30 | 45 | 12093274 |
| `route-grid` | Dijkstra routing over a directed cost grid with intermittent blocked roads. | 35 | 61 | 11601025 |
| `route-prefix-longest-match` | Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix. | 38 | 69 | 2083863 |
| `run-length-component-labeling` | Groups four-connected foreground regions using row runs and union-find. | 6 | 9 | 15105052 |
| `scan-adaptive-threshold` | Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths. | 38 | 69 | 12315165 |
| `scene-aabb-ray-candidates` | Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays. | 37 | 56 | 2501505 |
| `schroeder-audio` | Processes a synthesized audio track using two comb filters and an all-pass diffuser. | 10 | 16 | 5343638 |
| `sensor-alarm-hysteresis` | Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers. | 37 | 65 | 8939569 |
| `sensor-viterbi` | Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback. | 38 | 66 | 15284368 |
| `sliding-counting-filter` | Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit. | 38 | 72 | 5077513 |
| `slotted-page-vacuum` | Vacuums variable-width page records in place while keeping logical slot IDs stable. | 6 | 9 | 16216302 |
| `snapshot-merge-reconcile` | Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums. | 38 | 63 | 12336132 |
| `snowmelt-degree-day` | Simulates seasonal snow water equivalent and soil thaw with per-basin degree-day melt. | 10 | 16 | 13283960 |
| `spares-package-planning` | Finds minimum shipping cost across spare-part package types with stock limits and demand bands. | 38 | 59 | 9927376 |
| `sparse-bandwidth-reorder` | Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth. | 38 | 67 | 11774147 |
| `sparse-compatibility-match` | Assigns compatible jobs to sparse slots using augmenting paths for maximum cardinality. | 9 | 15 | 15705033 |
| `sparse-normal-projection` | Applies sparse normal equations with row weights and regularization to successive reconstruction frames. | 38 | 65 | 4733366 |
| `spatial-dbscan-grid` | Clusters scattered spatial observations with a grid-indexed DBSCAN neighborhood search. | 7 | 10 | 10300777 |
| `stereo-lookahead-peak-limiter` | Uses a monotone lookahead deque and a shared stereo envelope to limit transient peaks. | 7 | 11 | 2433159 |
| `stream-signatures` | Aho-Corasick matching over symbol streams with inherited suffix matches. | 35 | 62 | 5966995 |
| `streetlight-branch-energy-limits` | Runs neighborhood streetlight dimming with feeder caps, illumination constraints and temporally smoothed readings. | 29 | 45 | 4995269 |
| `subpixel-depth-raster` | Rasterizes projected triangles at pixel centers using integer edges and interpolated depth. | 38 | 66 | 15745267 |
| `subtitle-track-resolution` | Resolves overlapping subtitle cues by track priority and start time and records actual caption transitions. | 10 | 16 | 12695949 |
| `supply-bill-materials` | Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets. | 38 | 66 | 4854377 |
| `survey-polyline-decimation` | Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound. | 37 | 65 | 10221755 |
| `telemetry-lzss` | Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches. | 38 | 59 | 6290221 |
| `telemetry-prefix-code` | Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes. | 38 | 72 | 4582700 |
| `telemetry-range-envelope` | Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries. | 38 | 58 | 9866161 |
| `telemetry-rice-coder` | Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples. | 37 | 56 | 13888947 |
| `tempo-map-render` | Renders MIDI event timestamps from piecewise tempo changes with exact fractional-microsecond carry. | 9 | 14 | 6668743 |
| `terrain-components` | Union-find labeling of islands in tiled categorical terrain with per-region bounds. | 36 | 53 | 3652409 |
| `terrain-horizon-energy` | Computes directional terrain shadows and direct solar exposure from integer horizon envelopes. | 38 | 65 | 3743522 |
| `texture-atlas-placement` | Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking. | 37 | 70 | 13267812 |
| `texture-mip-sampler` | Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths. | 37 | 55 | 7263953 |
| `thermal-scan-adaptive-gain` | Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band. | 36 | 59 | 14791227 |
| `tile-haar-denoise` | Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images. | 38 | 58 | 6929992 |
| `tiled-matrix-accumulation` | Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema. | 38 | 71 | 15184663 |
| `time-window-event-join` | Joins observations across timestamp streams with a sliding keyed window and independent value sums. | 38 | 70 | 11740400 |
| `timetable-min-plus` | Computes minimum interchange costs for every pair of stops across commuter timetable snapshots. | 38 | 57 | 3515217 |
| `transit-headway` | Schedules 384 commuter trains across 288 stations with shared passenger queues, capacity and platform headways. | 10 | 15 | 632512 |
| `triangle-downsample` | Downsamples telemetry charts using the largest triangle across adjacent sample buckets. | 9 | 13 | 4301576 |
| `video-block-motion-search` | Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking. | 38 | 58 | 4096406 |
| `vision-convolution-inference` | Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling. | 38 | 58 | 1540948 |
| `voxel-interior-surface` | Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities. | 38 | 63 | 15014893 |
| `warehouse-elevator-pallet-repacking` | Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane. | 30 | 45 | 13033082 |
| `warehouse-hash-join` | Build-side chaining and grouped fact/dimension aggregation with duplicate keys. | 37 | 69 | 15999026 |
| `warehouse-pick-route` | Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt. | 38 | 64 | 1308257 |
| `warp-sensor-track` | Aligns sensor traces with bounded dynamic time warping and a penalty for skipped samples. | 10 | 15 | 7891242 |
| `wave-pcm-window-meter` | Parses stereo WAVE chunks and reports windowed PCM peak and RMS levels. | 8 | 12 | 12057781 |
| `wayfinding-label-placement` | Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding. | 38 | 67 | 652941 |
| `weighted-calendar` | Stable sort, binary-search predecessor index, DP and optimal job reconstruction. | 37 | 56 | 10363262 |
| `weighted-keyframe-interpolator` | Interpolates joint tracks with cubic Hermite keyframes and signed tangents. | 10 | 15 | 9956791 |
| `work-stealing-scheduler` | Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement. | 38 | 65 | 12152040 |

## Compiler Stress

- V1 packet dispatch exercises a 192-class branch table, deep structured control flow, cyclic validation and guarded numeric traps.
- V2 signal filtering carries integer, floating-point and SIMD state through multi-value loops. A bounded memory grow is followed by a partially overlapping copy across the old page boundary.
- V3 query execution combines a GC subtype hierarchy, branching casts, indirect and typed-reference tail calls, exception capture and rethrow.
- The generated freight ruleset exercises 10,368 region and service-class clauses with nested region and service branch tables. Its V2 profile computes paired results, and V3 selects a typed quotation function.

## Coverage Audit

`node scripts/coverage-report.mjs --json` reports all static instruction pairs within function bodies, their occurrence counts and their module counts. It also reports encoded function body sizes, instruction counts, nesting, branch-table targets and pairwise feature co-occurrence. Static pair counts describe the binaries. Hotness depends on runtime execution.

The [published coverage report](coverage-report.json) contains the per-tier and combined distributions and full opcode-pair inventory.

Set `GLORP_COVERAGE_CACHE` to a local directory to reuse static analysis on subsequent runs. The cache keys each entry by the exact Wasm bytes, analyzer sources, and tool versions. The report reads current workload metadata on every run. Runtime verification is independent of this cache.

The report also includes opcode frequencies in function bodies and the byte sizes of code, data and custom section payloads. For a structural diversity check, it fingerprints each function's opcode sequence and compares the resulting multisets across modules. The fingerprints ignore instruction operands and function order. They can surface modules worth reviewing for duplication, including modules whose constants and data differ.

## Language Matrix

The table records the workload counts across all tiers. The [expansion inventory](scripts/tier-expansion-inventory.mjs) tracks the original cohort and additions by tier, language, and complexity.

| Language | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| AssemblyScript | 216 | 178 | 48 | 442 |
| C | 263 | 238 | 401 | 902 |
| C++ | 140 | 140 | 294 | 574 |
| C3 | 223 | 236 | 154 | 613 |
| D | 257 | 281 | 303 | 841 |
| Dart | 0 | 0 | 101 | 101 |
| Fortran | 115 | 0 | 0 | 115 |
| Go (TinyGo) | 251 | 208 | 0 | 459 |
| Grain | 109 | 108 | 99 | 316 |
| Java | 113 | 113 | 101 | 327 |
| JavaScript | 0 | 110 | 100 | 210 |
| Kotlin | 0 | 0 | 101 | 101 |
| Lys | 115 | 64 | 0 | 179 |
| MoonBit | 123 | 281 | 387 | 791 |
| Motoko | 0 | 99 | 100 | 199 |
| Nim | 202 | 233 | 241 | 676 |
| OCaml | 0 | 0 | 101 | 101 |
| Odin | 263 | 237 | 0 | 500 |
| Onyx | 115 | 64 | 0 | 179 |
| Rust | 220 | 198 | 293 | 711 |
| Virgil | 115 | 0 | 89 | 204 |
| Vivi | 101 | 0 | 0 | 101 |
| Wa | 0 | 115 | 0 | 115 |
| Wado | 0 | 0 | 101 | 101 |
| Walt | 115 | 65 | 0 | 180 |
| WAT | 22 | 31 | 80 | 133 |
| WebBS | 114 | 63 | 0 | 177 |
| WX | 3 | 115 | 0 | 118 |
| Zig | 263 | 281 | 364 | 908 |

## Category Matrix (33 Domains)

| Category | v1 | v2 | v3 | Total |
|---|---:|---:|---:|---:|
| `audio` | 55 | 71 | 79 | 205 |
| `bioinformatics` | 34 | 34 | 34 | 102 |
| `compiler-stress` | 2 | 2 | 2 | 6 |
| `compilers` | 57 | 58 | 59 | 174 |
| `compression` | 41 | 75 | 81 | 197 |
| `cross-compiler` | 2048 | 1657 | 1476 | 5181 |
| `crypto` | 35 | 35 | 35 | 105 |
| `databases` | 58 | 83 | 85 | 226 |
| `dataprocessing` | 0 | 0 | 1 | 1 |
| `ecs` | 6 | 0 | 0 | 6 |
| `edge` | 45 | 64 | 58 | 167 |
| `emulators` | 51 | 67 | 62 | 180 |
| `finance` | 47 | 73 | 75 | 195 |
| `fluids` | 52 | 65 | 78 | 195 |
| `gameai` | 51 | 64 | 57 | 172 |
| `geometry` | 46 | 66 | 86 | 198 |
| `graphics2d` | 51 | 69 | 79 | 199 |
| `graphs` | 48 | 62 | 72 | 182 |
| `image` | 55 | 59 | 82 | 196 |
| `indexing` | 48 | 68 | 75 | 191 |
| `linalg` | 52 | 72 | 75 | 199 |
| `ml` | 49 | 63 | 77 | 189 |
| `networking` | 49 | 62 | 49 | 160 |
| `parsing` | 51 | 71 | 77 | 199 |
| `physics` | 52 | 63 | 78 | 193 |
| `rendering3d` | 47 | 59 | 76 | 182 |
| `robotics` | 54 | 58 | 79 | 191 |
| `scientific` | 49 | 63 | 73 | 185 |
| `serialization` | 46 | 67 | 76 | 189 |
| `solvers` | 51 | 49 | 60 | 160 |
| `video` | 52 | 61 | 74 | 187 |
| `vm` | 44 | 66 | 56 | 166 |
| `wasm-runtime` | 32 | 32 | 32 | 96 |

## Real Open-Source Library Integration

Real-world workloads actively compile and link real open-source libraries, crates, and packages rather than hand-rolling every dependency:
- **C / C++ (`vendor/` + `shared/wasm_shim/`)**: 39 pinned permissive-licensed OSS libraries (`sqlite3`, `zstd`, `brotli`, `zlib`, `libdeflate`, `lz4`, `miniz`, `bzip2`, `snappy`, `heatshrink`, `lua`, `quickjs-ng`, `wren`, `cJSON`, `yyjson`, `simdjson`, `cmark`, `md4c`, `pugixml`, `tinyxml2`, `mpack`, `tomlc99`, `stb`, `lodepng`, `qoi`, `dr_libs`, `kissfft`, `monocypher`, `BLAKE3`, `xxHash`, `tiny-AES-c`, `libtommath`, `earcut.hpp`, `meshoptimizer`, `tinyexpr`, `picohttpparser`, `tiny-regex-c`, `CRoaring`, `kissat`) with full licenses in `LICENSES/` and credits in `NOTICE`.
- **Rust (`Cargo.toml` + `Cargo.lock`)**: Real crates from crates.io (`serde_json`, `flate2`, `miniz_oxide`, `lz4_flex`, `ruzstd`, `brotli`, `snap`, `sha2`, `sha3`, `blake2`, `blake3`, `chacha20poly1305`, `aes-gcm`, `ed25519-dalek`, `x25519-dalek`, `nalgebra`, `glam`, `rustfft`, `petgraph`, `pathfinding`, `roaring`, `pulldown-cmark`, `regex-lite`, `nom`, `csv`, `toml`, `quick-xml`, `roxmltree`, `qoi`, `png`, `tiny-skia`, `ttf-parser`, `lyon_tessellation`, `num-bigint`, `rand_chacha`, `wasmparser`, `sqlparser`, `varisat`, etc.).
- **Go / TinyGo (`go.mod`)**: Go standard library packages (`compress/flate`, `compress/gzip`, `compress/lzw`, `crypto/sha256`, `crypto/sha512`, `crypto/aes`, `encoding/json`, `encoding/xml`, `encoding/csv`, `encoding/asn1`, `math/big`, `regexp`, `container/heap`, `net/url`, `html`, `image/png`) + Go OSS modules.
- **Zig (`build.zig`)**: Zig standard library (`std.compress`, `std.crypto`, `std.json`, `std.hash`, `std.math.big`, `std.sort`, `std.Treap`, `std.PriorityQueue`) targeting both `wasm32` and `wasm64`.
- **MoonBit (`moon.mod`)**: `moonbitlang/core` immutable & mutable collections, JSON, BigInt, Buffer, Deque, PriorityQueue targeting both `wasm` (v2) and `wasm-gc` (v3).

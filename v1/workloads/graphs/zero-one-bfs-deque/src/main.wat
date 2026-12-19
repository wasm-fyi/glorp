;; 0-1 BFS Deque Shortest Path & Parity Grid Solver (WebAssembly 1.0 MVP)
;;
;; Handwritten MVP WAT implementation using a circular double-ended queue
;; (push_front for 0-weight edges, push_back for 1-weight edges) to solve
;; shortest paths in O(V + E) over 64x64x2 = 8192-state parity-gated grids.
;;
;; Linear Memory Layout (4 pages = 256 KiB):
;;   0x00000 .. 0x00FFF : grid_cell[4096] (u8 per cell)
;;   0x04000 .. 0x0BFFF : dist[8192]      (i32 per state)
;;   0x0C000 .. 0x0DFFF : visited[8192]   (u8 per state)
;;   0x0E000 .. 0x15FFF : parent[8192]    (i32 per state)
;;   0x18000 .. 0x37FFF : deque[32768]    (i32 circular deque, mask = 32767)
;;   0x38000 .. 0x3800F : dx[4] = { 1, 0, -1, 0 }
;;   0x38010 .. 0x3801F : dy[4] = { 0, 1, 0, -1 }

(module
  (memory 4)

  ;; Direction delta tables: dx = [1, 0, -1, 0], dy = [0, 1, 0, -1]
  (data (i32.const 0x38000)
    "\01\00\00\00\00\00\00\00\ff\ff\ff\ff\00\00\00\00"
    "\00\00\00\00\01\00\00\00\00\00\00\00\ff\ff\ff\ff"
  )

  ;; FNV-1a 64-bit mixing helper: h = (h ^ val) * 1099511628211
  (func $fnv1a_mix (param $h i64) (param $val i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $val))
      (i64.const 1099511628211)
    )
  )

  ;; Xorshift32 deterministic PRNG step
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))
    (local.get $s)
  )

  ;; Generate a deterministic 64x64 parity-grid into memory[0x00000..0x00FFF].
  ;; Returns updated PRNG seed.
  ;; Cell bit flags:
  ;;   bits 0..1 : preferred 0-cost outgoing direction (0=E, 1=S, 2=W, 3=N)
  ;;   bit  2    : 0x04 parity-flip gate (flips state parity on entry)
  ;;   bit  3    : 0x08 phase-0-only gate (blocked when current parity == 1)
  ;;   bit  4    : 0x10 phase-1-only gate (blocked when current parity == 0)
  ;;   bit  5    : 0x20 solid wall (blocked in both parities)
  ;;   bit  6    : 0x40 parity-1 express bridge (0-cost entry when parity == 1)
  (func $generate_grid (param $seed i32) (result i32)
    (local $i i32)
    (local $r i32)
    (local $cell i32)
    (local $bucket i32)
    (local $x i32)
    (local $y i32)

    (local.set $i (i32.const 0))
    (block $done
      (loop $fill
        (br_if $done (i32.ge_u (local.get $i) (i32.const 4096)))

        (local.set $seed (call $xorshift32 (local.get $seed)))
        (local.set $r (local.get $seed))

        ;; Base preferred direction (bits 0..1)
        (local.set $cell (i32.and (local.get $r) (i32.const 3)))

        ;; Feature bucket in 0..63
        (local.set $bucket (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 63)))

        ;; Solid wall: buckets 0..5 (~9.4%)
        (if (i32.lt_u (local.get $bucket) (i32.const 6))
          (then
            (local.set $cell (i32.or (local.get $cell) (i32.const 0x20)))
          )
          (else
            ;; Phase-0-only gate: buckets 6..12 (~10.9%)
            (if (i32.lt_u (local.get $bucket) (i32.const 13))
              (then
                (local.set $cell (i32.or (local.get $cell) (i32.const 0x08)))
              )
              (else
                ;; Phase-1-only gate: buckets 13..19 (~10.9%)
                (if (i32.lt_u (local.get $bucket) (i32.const 20))
                  (then
                    (local.set $cell (i32.or (local.get $cell) (i32.const 0x10)))
                  )
                )
              )
            )
          )
        )

        ;; Parity-flip gate: independent bit test (~25% of non-solid cells)
        (if (i32.eq (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 3)) (i32.const 0))
          (then
            (local.set $cell (i32.or (local.get $cell) (i32.const 0x04)))
          )
        )

        ;; Parity-1 express 0-cost bridge: (~12.5% of cells)
        (if (i32.eq (i32.and (i32.shr_u (local.get $r) (i32.const 20)) (i32.const 7)) (i32.const 0))
          (then
            (local.set $cell (i32.or (local.get $cell) (i32.const 0x40)))
          )
        )

        ;; Keep the four corner regions (2x2) free of walls so start/goals are always open
        (local.set $x (i32.and (local.get $i) (i32.const 63)))
        (local.set $y (i32.shr_u (local.get $i) (i32.const 6)))
        (if
          (i32.and
            (i32.or (i32.lt_u (local.get $x) (i32.const 2)) (i32.ge_u (local.get $x) (i32.const 62)))
            (i32.or (i32.lt_u (local.get $y) (i32.const 2)) (i32.ge_u (local.get $y) (i32.const 62)))
          )
          (then
            (local.set $cell (i32.and (local.get $cell) (i32.const 0x47)))
          )
        )

        (i32.store8 (local.get $i) (local.get $cell))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $fill)
      )
    )

    (local.get $seed)
  )

  ;; Run 0-1 BFS from $src_state across all 8192 states using a circular deque.
  ;; Returns total number of deque relaxations performed.
  (func $run_01_bfs (param $src_state i32) (result i32)
    (local $i i32)
    (local $head i32)
    (local $tail i32)
    (local $u i32)
    (local $du i32)
    (local $parity i32)
    (local $cell_idx i32)
    (local $x i32)
    (local $y i32)
    (local $pref_dir i32)
    (local $dir i32)
    (local $nx i32)
    (local $ny i32)
    (local $ncell_idx i32)
    (local $ncell i32)
    (local $nparity i32)
    (local $w i32)
    (local $v i32)
    (local $nd i32)
    (local $v_dist_addr i32)
    (local $relax_count i32)

    ;; Initialize dist[0..8191] = INF (0x3FFFFFFF), visited = 0, parent = -1
    (local.set $i (i32.const 0))
    (block $init_done
      (loop $init_loop
        (br_if $init_done (i32.ge_u (local.get $i) (i32.const 8192)))
        (i32.store
          (i32.add (i32.const 0x04000) (i32.shl (local.get $i) (i32.const 2)))
          (i32.const 0x3FFFFFFF)
        )
        (i32.store8
          (i32.add (i32.const 0x0C000) (local.get $i))
          (i32.const 0)
        )
        (i32.store
          (i32.add (i32.const 0x0E000) (i32.shl (local.get $i) (i32.const 2)))
          (i32.const -1)
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $init_loop)
      )
    )

    ;; Seed source state at dist = 0 in circular deque
    (i32.store
      (i32.add (i32.const 0x04000) (i32.shl (local.get $src_state) (i32.const 2)))
      (i32.const 0)
    )
    (local.set $head (i32.const 0))
    (local.set $tail (i32.const 1))
    (i32.store (i32.const 0x18000) (local.get $src_state))
    (local.set $relax_count (i32.const 0))

    ;; Main 0-1 BFS deque loop
    (block $bfs_done
      (loop $bfs_loop
        (br_if $bfs_done (i32.eq (local.get $head) (local.get $tail)))

        ;; Pop front: u = deque[head]; head = (head + 1) & 32767
        (local.set $u
          (i32.load
            (i32.add (i32.const 0x18000) (i32.shl (local.get $head) (i32.const 2)))
          )
        )
        (local.set $head (i32.and (i32.add (local.get $head) (i32.const 1)) (i32.const 32767)))

        ;; Skip if already settled (may have been pushed back then earlier pushed front)
        (if (i32.load8_u (i32.add (i32.const 0x0C000) (local.get $u)))
          (then
            (br $bfs_loop)
          )
        )
        (i32.store8 (i32.add (i32.const 0x0C000) (local.get $u)) (i32.const 1))

        (local.set $du
          (i32.load
            (i32.add (i32.const 0x04000) (i32.shl (local.get $u) (i32.const 2)))
          )
        )
        (local.set $parity (i32.and (local.get $u) (i32.const 1)))
        (local.set $cell_idx (i32.shr_u (local.get $u) (i32.const 1)))
        (local.set $x (i32.and (local.get $cell_idx) (i32.const 63)))
        (local.set $y (i32.shr_u (local.get $cell_idx) (i32.const 6)))
        (local.set $pref_dir (i32.and (i32.load8_u (local.get $cell_idx)) (i32.const 3)))

        ;; Explore 4 cardinal neighbors
        (local.set $dir (i32.const 0))
        (block $dir_done
          (loop $dir_loop
            (br_if $dir_done (i32.ge_u (local.get $dir) (i32.const 4)))

            (block $next_dir
              (local.set $nx
                (i32.add
                  (local.get $x)
                  (i32.load (i32.add (i32.const 0x38000) (i32.shl (local.get $dir) (i32.const 2))))
                )
              )
              (local.set $ny
                (i32.add
                  (local.get $y)
                  (i32.load (i32.add (i32.const 0x38010) (i32.shl (local.get $dir) (i32.const 2))))
                )
              )

              ;; Unsigned bounds check catches both < 0 and >= 64
              (br_if $next_dir (i32.ge_u (local.get $nx) (i32.const 64)))
              (br_if $next_dir (i32.ge_u (local.get $ny) (i32.const 64)))

              (local.set $ncell_idx (i32.or (i32.shl (local.get $ny) (i32.const 6)) (local.get $nx)))
              (local.set $ncell (i32.load8_u (local.get $ncell_idx)))

              ;; Solid wall check
              (br_if $next_dir (i32.and (local.get $ncell) (i32.const 0x20)))

              ;; Parity-gated wall check:
              ;;   parity == 1 blocked by 0x08; parity == 0 blocked by 0x10
              (if (local.get $parity)
                (then
                  (br_if $next_dir (i32.and (local.get $ncell) (i32.const 0x08)))
                )
                (else
                  (br_if $next_dir (i32.and (local.get $ncell) (i32.const 0x10)))
                )
              )

              ;; Compute next parity (flip if bit 2 set on destination cell)
              (local.set $nparity
                (i32.xor
                  (local.get $parity)
                  (i32.and (i32.shr_u (local.get $ncell) (i32.const 2)) (i32.const 1))
                )
              )

              ;; Edge weight in {0, 1}:
              ;;   0 if moving along preferred arrow OR (parity==1 && express bridge)
              ;;   1 otherwise
              (if
                (i32.or
                  (i32.eq (local.get $dir) (local.get $pref_dir))
                  (i32.and
                    (local.get $parity)
                    (i32.ne (i32.and (local.get $ncell) (i32.const 0x40)) (i32.const 0))
                  )
                )
                (then (local.set $w (i32.const 0)))
                (else (local.set $w (i32.const 1)))
              )

              (local.set $v (i32.or (i32.shl (local.get $ncell_idx) (i32.const 1)) (local.get $nparity)))
              (local.set $nd (i32.add (local.get $du) (local.get $w)))
              (local.set $v_dist_addr (i32.add (i32.const 0x04000) (i32.shl (local.get $v) (i32.const 2))))

              (if (i32.lt_s (local.get $nd) (i32.load (local.get $v_dist_addr)))
                (then
                  (i32.store (local.get $v_dist_addr) (local.get $nd))
                  (i32.store
                    (i32.add (i32.const 0x0E000) (i32.shl (local.get $v) (i32.const 2)))
                    (local.get $u)
                  )
                  (local.set $relax_count (i32.add (local.get $relax_count) (i32.const 1)))

                  ;; 0-weight edge -> push_front; 1-weight edge -> push_back
                  (if (i32.eqz (local.get $w))
                    (then
                      (local.set $head (i32.and (i32.sub (local.get $head) (i32.const 1)) (i32.const 32767)))
                      (i32.store
                        (i32.add (i32.const 0x18000) (i32.shl (local.get $head) (i32.const 2)))
                        (local.get $v)
                      )
                    )
                    (else
                      (i32.store
                        (i32.add (i32.const 0x18000) (i32.shl (local.get $tail) (i32.const 2)))
                        (local.get $v)
                      )
                      (local.set $tail (i32.and (i32.add (local.get $tail) (i32.const 1)) (i32.const 32767)))
                    )
                  )
                )
              )
            )

            (local.set $dir (i32.add (local.get $dir) (i32.const 1)))
            (br $dir_loop)
          )
        )

        (br $bfs_loop)
      )
    )

    (local.get $relax_count)
  )

  ;; Verify triangle inequality dist[v] <= dist[u] + w across all 8192 states,
  ;; walk parent pointers from goal states back to source, and mix all results
  ;; into the 64-bit FNV-1a checksum. Returns 0xDEAD0001 if any invariant fails.
  (func $verify_and_hash (param $h i64) (param $src_state i32) (param $goal_base i32) (result i64)
    (local $u i32)
    (local $du i32)
    (local $parity i32)
    (local $cell_idx i32)
    (local $x i32)
    (local $y i32)
    (local $pref_dir i32)
    (local $dir i32)
    (local $nx i32)
    (local $ny i32)
    (local $ncell_idx i32)
    (local $ncell i32)
    (local $nparity i32)
    (local $w i32)
    (local $v i32)
    (local $dv i32)
    (local $reachable i32)
    (local $max_dist i32)
    (local $sum_dist i64)
    (local $cur i32)
    (local $steps i32)
    (local $gp i32)

    (local.set $reachable (i32.const 0))
    (local.set $max_dist (i32.const 0))
    (local.set $sum_dist (i64.const 0))

    (local.set $u (i32.const 0))
    (block $v_done
      (loop $v_loop
        (br_if $v_done (i32.ge_u (local.get $u) (i32.const 8192)))

        (local.set $du
          (i32.load (i32.add (i32.const 0x04000) (i32.shl (local.get $u) (i32.const 2))))
        )

        (if (i32.lt_s (local.get $du) (i32.const 0x3FFFFFFF))
          (then
            (local.set $reachable (i32.add (local.get $reachable) (i32.const 1)))
            (if (i32.gt_s (local.get $du) (local.get $max_dist))
              (then (local.set $max_dist (local.get $du)))
            )
            (local.set $sum_dist
              (i64.add (local.get $sum_dist) (i64.extend_i32_u (local.get $du)))
            )
            ;; Sample every 8th state directly into checksum for positional sensitivity
            (if (i32.eqz (i32.and (local.get $u) (i32.const 7)))
              (then
                (local.set $h
                  (call $fnv1a_mix
                    (local.get $h)
                    (i64.or
                      (i64.shl (i64.extend_i32_u (local.get $u)) (i64.const 16))
                      (i64.extend_i32_u (local.get $du))
                    )
                  )
                )
              )
            )

            ;; Verify shortest-path triangle inequality on all valid outgoing edges
            (local.set $parity (i32.and (local.get $u) (i32.const 1)))
            (local.set $cell_idx (i32.shr_u (local.get $u) (i32.const 1)))
            (local.set $x (i32.and (local.get $cell_idx) (i32.const 63)))
            (local.set $y (i32.shr_u (local.get $cell_idx) (i32.const 6)))
            (local.set $pref_dir (i32.and (i32.load8_u (local.get $cell_idx)) (i32.const 3)))

            (local.set $dir (i32.const 0))
            (block $chk_done
              (loop $chk_loop
                (br_if $chk_done (i32.ge_u (local.get $dir) (i32.const 4)))
                (block $chk_next
                  (local.set $nx
                    (i32.add
                      (local.get $x)
                      (i32.load (i32.add (i32.const 0x38000) (i32.shl (local.get $dir) (i32.const 2))))
                    )
                  )
                  (local.set $ny
                    (i32.add
                      (local.get $y)
                      (i32.load (i32.add (i32.const 0x38010) (i32.shl (local.get $dir) (i32.const 2))))
                    )
                  )
                  (br_if $chk_next (i32.ge_u (local.get $nx) (i32.const 64)))
                  (br_if $chk_next (i32.ge_u (local.get $ny) (i32.const 64)))

                  (local.set $ncell_idx (i32.or (i32.shl (local.get $ny) (i32.const 6)) (local.get $nx)))
                  (local.set $ncell (i32.load8_u (local.get $ncell_idx)))
                  (br_if $chk_next (i32.and (local.get $ncell) (i32.const 0x20)))
                  (if (local.get $parity)
                    (then (br_if $chk_next (i32.and (local.get $ncell) (i32.const 0x08))))
                    (else (br_if $chk_next (i32.and (local.get $ncell) (i32.const 0x10))))
                  )

                  (local.set $nparity
                    (i32.xor
                      (local.get $parity)
                      (i32.and (i32.shr_u (local.get $ncell) (i32.const 2)) (i32.const 1))
                    )
                  )
                  (if
                    (i32.or
                      (i32.eq (local.get $dir) (local.get $pref_dir))
                      (i32.and
                        (local.get $parity)
                        (i32.ne (i32.and (local.get $ncell) (i32.const 0x40)) (i32.const 0))
                      )
                    )
                    (then (local.set $w (i32.const 0)))
                    (else (local.set $w (i32.const 1)))
                  )

                  (local.set $v (i32.or (i32.shl (local.get $ncell_idx) (i32.const 1)) (local.get $nparity)))
                  (local.set $dv
                    (i32.load (i32.add (i32.const 0x04000) (i32.shl (local.get $v) (i32.const 2))))
                  )
                  (if (i32.gt_s (local.get $dv) (i32.add (local.get $du) (local.get $w)))
                    (then (return (i64.const 0xDEAD0001)))
                  )
                )
                (local.set $dir (i32.add (local.get $dir) (i32.const 1)))
                (br $chk_loop)
              )
            )
          )
        )

        (local.set $u (i32.add (local.get $u) (i32.const 1)))
        (br $v_loop)
      )
    )

    ;; Reconstruct shortest path from both parities of the goal cell via parent[]
    (local.set $gp (i32.const 0))
    (block $gp_done
      (loop $gp_loop
        (br_if $gp_done (i32.ge_u (local.get $gp) (i32.const 2)))
        (local.set $cur (i32.or (local.get $goal_base) (local.get $gp)))
        (local.set $du
          (i32.load (i32.add (i32.const 0x04000) (i32.shl (local.get $cur) (i32.const 2))))
        )
        (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $du))))
        (if (i32.lt_s (local.get $du) (i32.const 0x3FFFFFFF))
          (then
            (local.set $steps (i32.const 0))
            (block $walk_done
              (loop $walk_loop
                (br_if $walk_done (i32.eq (local.get $cur) (local.get $src_state)))
                (local.set $cur
                  (i32.load (i32.add (i32.const 0x0E000) (i32.shl (local.get $cur) (i32.const 2))))
                )
                (if (i32.lt_s (local.get $cur) (i32.const 0))
                  (then (return (i64.const 0xDEAD0002)))
                )
                (local.set $steps (i32.add (local.get $steps) (i32.const 1)))
                (if (i32.gt_u (local.get $steps) (i32.const 8192))
                  (then (return (i64.const 0xDEAD0003)))
                )
                (br $walk_loop)
              )
            )
            (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $steps))))
          )
        )
        (local.set $gp (i32.add (local.get $gp) (i32.const 1)))
        (br $gp_loop)
      )
    )

    ;; Fold aggregate graph statistics
    (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $reachable))))
    (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $max_dist))))
    (local.set $h (call $fnv1a_mix (local.get $h) (local.get $sum_dist)))
    (local.get $h)
  )

  ;; Pure, idempotent benchmark entry point.
  ;; Runs 16 procedurally generated 64x64x2 parity-grid 0-1 BFS instances,
  ;; verifies shortest-path optimality & parent reconstruction, and returns u64 FNV-1a digest.
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $seed i32)
    (local $src_state i32)
    (local $goal_base i32)
    (local $relax i32)
    (local $h i64)

    ;; FNV-1a 64-bit offset basis (14695981039346656037)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $seed (i32.const 0x9E3779B9))
    (local.set $round (i32.const 0))

    (block $done
      (loop $rounds
        (br_if $done (i32.ge_u (local.get $round) (i32.const 16)))

        (local.set $seed (call $generate_grid (local.get $seed)))

        ;; Alternate source and target corners & initial parities across rounds
        (if (i32.and (local.get $round) (i32.const 1))
          (then
            ;; Start at (63, 0) parity 1 -> goal at (0, 63)
            (local.set $src_state (i32.const 127))
            (local.set $goal_base (i32.const 8064))
          )
          (else
            ;; Start at (0, 0) parity 0 -> goal at (63, 63)
            (local.set $src_state (i32.const 0))
            (local.set $goal_base (i32.const 8190))
          )
        )

        (local.set $relax (call $run_01_bfs (local.get $src_state)))
        (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $relax))))
        (local.set $h (call $verify_and_hash (local.get $h) (local.get $src_state) (local.get $goal_base)))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $rounds)
      )
    )

    (local.get $h)
  )
)

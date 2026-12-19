(module
  ;; ==========================================================================
  ;; hungarian-kuhn-munkres: O(n^3) Jonker-Volgenant / Kuhn-Munkres Shortest
  ;; Augmenting Path Solver for Dense Bipartite Minimum-Weight Assignment.
  ;;
  ;; Wasm 3.0 Features Actively Exercised:
  ;;   - memory64: Both linear memories use 64-bit addressing (`i64` offsets)
  ;;   - multi-memory: Dedicated `$cost_mem` (N x N dense cost matrix) and
  ;;                   `$state_mem` (dual potentials u/v, slack minv, matching p,
  ;;                   augmenting parent trail way, visited mask used)
  ;;   - branch-hinting: `@metadata.code.branch_hint` annotations on hot inner
  ;;                   relaxation, dual-update, and augmenting-path loops
  ;; ==========================================================================

  ;; Memory 0 (memory64): Dense 1-indexed (N+1)x(N+1) i64 cost matrix (up to N=250 -> 504 KiB)
  (memory $cost_mem i64 8)

  ;; Memory 1 (memory64): Dual potentials, slack array, matching & augmenting parent trail
  ;;   0x0000: u[0..255]     (i64, 2048 B) - row dual potentials
  ;;   0x0800: v[0..255]     (i64, 2048 B) - column dual potentials
  ;;   0x1000: minv[0..255]  (i64, 2048 B) - column slack values
  ;;   0x1800: p[0..255]     (i32, 1024 B) - col -> assigned row matching
  ;;   0x1C00: way[0..255]   (i32, 1024 B) - augmenting predecessor trail
  ;;   0x2000: used[0..255]  (i32, 1024 B) - visited column flags
  ;;   0x2400: ans[0..255]   (i32, 1024 B) - final row -> col assignment
  ;;   0x2800: seen[0..255]  (i32, 1024 B) - permutation verifier marks
  ;;   0x3000: pts_x[0..255] (i64, 2048 B) - 2D metric supply/demand X coords
  ;;   0x3800: pts_y[0..255] (i64, 2048 B) - 2D metric supply/demand Y coords
  (memory $state_mem i64 2)

  ;; Base byte addresses in $state_mem (i64 for memory64)
  (global $OFF_U     i64 (i64.const 0x0000))
  (global $OFF_V     i64 (i64.const 0x0800))
  (global $OFF_MINV  i64 (i64.const 0x1000))
  (global $OFF_P     i64 (i64.const 0x1800))
  (global $OFF_WAY   i64 (i64.const 0x1C00))
  (global $OFF_USED  i64 (i64.const 0x2000))
  (global $OFF_ANS   i64 (i64.const 0x2400))
  (global $OFF_SEEN  i64 (i64.const 0x2800))
  (global $OFF_PTS_X i64 (i64.const 0x3000))
  (global $OFF_PTS_Y i64 (i64.const 0x3800))

  (global $INF i64 (i64.const 0x3FFFFFFFFFFFFFFF))

  ;; Mutable PRNG & telemetry state (reset every benchmark() invocation)
  (global $rng (mut i64) (i64.const 0))
  (global $total_augments (mut i64) (i64.const 0))
  (global $total_relaxations (mut i64) (i64.const 0))

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 PRNG & FNV-1a Mixer
  ;; --------------------------------------------------------------------------
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; Memory64 address helper for $cost_mem: C[row][col] at ((row * stride + col) << 3)
  (func $cost_addr (param $stride i64) (param $row i64) (param $col i64) (result i64)
    (i64.shl (i64.add (i64.mul (local.get $row) (local.get $stride)) (local.get $col)) (i64.const 3))
  )

  ;; --------------------------------------------------------------------------
  ;; Dense Cost Matrix Generators (writing directly into $cost_mem via i64)
  ;; --------------------------------------------------------------------------

  ;; 1. Uniform random dense integer cost matrix in [0, range)
  (func $gen_random_matrix (param $n i64) (param $range i64)
    (local $stride i64)
    (local $i i64)
    (local $j i64)
    (local $row_base i64)

    (local.set $stride (i64.add (local.get $n) (i64.const 1)))
    (local.set $i (i64.const 1))
    (loop $ri
      (if (i64.le_u (local.get $i) (local.get $n))
        (then
          (local.set $row_base (i64.shl (i64.mul (local.get $i) (local.get $stride)) (i64.const 3)))
          (local.set $j (i64.const 1))
          (loop $cj
            (if (i64.le_u (local.get $j) (local.get $n))
              (then
                (i64.store $cost_mem
                  (i64.add (local.get $row_base) (i64.shl (local.get $j) (i64.const 3)))
                  (i64.rem_u (call $next_u64) (local.get $range)))
                (local.set $j (i64.add (local.get $j) (i64.const 1)))
                (br $cj)
              )
            )
          )
          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $ri)
        )
      )
    )
  )

  ;; 2. 2D Metric Euclidean Squared-Distance Assignment Matrix
  ;;    Generates N supply points and N demand points in [0, 4096)^2 stored in $state_mem
  (func $gen_metric_2d_matrix (param $n i64)
    (local $stride i64)
    (local $i i64)
    (local $j i64)
    (local $sx i64) (local $sy i64)
    (local $dx i64) (local $dy i64)
    (local $row_base i64)

    ;; Generate 2*N points: supply [0..N-1], demand [N..2N-1]
    (local.set $i (i64.const 0))
    (loop $gp
      (if (i64.lt_u (local.get $i) (i64.shl (local.get $n) (i64.const 1)))
        (then
          (i64.store $state_mem
            (i64.add (global.get $OFF_PTS_X) (i64.shl (local.get $i) (i64.const 3)))
            (i64.and (call $next_u64) (i64.const 4095)))
          (i64.store $state_mem
            (i64.add (global.get $OFF_PTS_Y) (i64.shl (local.get $i) (i64.const 3)))
            (i64.and (call $next_u64) (i64.const 4095)))
          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $gp)
        )
      )
    )

    (local.set $stride (i64.add (local.get $n) (i64.const 1)))
    (local.set $i (i64.const 1))
    (loop $ri
      (if (i64.le_u (local.get $i) (local.get $n))
        (then
          (local.set $sx (i64.load $state_mem (i64.add (global.get $OFF_PTS_X) (i64.shl (i64.sub (local.get $i) (i64.const 1)) (i64.const 3)))))
          (local.set $sy (i64.load $state_mem (i64.add (global.get $OFF_PTS_Y) (i64.shl (i64.sub (local.get $i) (i64.const 1)) (i64.const 3)))))
          (local.set $row_base (i64.shl (i64.mul (local.get $i) (local.get $stride)) (i64.const 3)))
          (local.set $j (i64.const 1))
          (loop $cj
            (if (i64.le_u (local.get $j) (local.get $n))
              (then
                (local.set $dx (i64.sub (local.get $sx)
                  (i64.load $state_mem (i64.add (global.get $OFF_PTS_X) (i64.shl (i64.add (local.get $n) (i64.sub (local.get $j) (i64.const 1))) (i64.const 3))))))
                (local.set $dy (i64.sub (local.get $sy)
                  (i64.load $state_mem (i64.add (global.get $OFF_PTS_Y) (i64.shl (i64.add (local.get $n) (i64.sub (local.get $j) (i64.const 1))) (i64.const 3))))))
                (i64.store $cost_mem
                  (i64.add (local.get $row_base) (i64.shl (local.get $j) (i64.const 3)))
                  (i64.add (i64.mul (local.get $dx) (local.get $dx)) (i64.mul (local.get $dy) (local.get $dy))))
                (local.set $j (i64.add (local.get $j) (i64.const 1)))
                (br $cj)
              )
            )
          )
          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $ri)
        )
      )
    )
  )

  ;; 3. Structured Adversarial Modular + Perturbed Matrix (high dual degeneracy)
  (func $gen_adversarial_matrix (param $n i64)
    (local $stride i64)
    (local $i i64)
    (local $j i64)
    (local $row_base i64)
    (local $c i64)

    (local.set $stride (i64.add (local.get $n) (i64.const 1)))
    (local.set $i (i64.const 1))
    (loop $ri
      (if (i64.le_u (local.get $i) (local.get $n))
        (then
          (local.set $row_base (i64.shl (i64.mul (local.get $i) (local.get $stride)) (i64.const 3)))
          (local.set $j (i64.const 1))
          (loop $cj
            (if (i64.le_u (local.get $j) (local.get $n))
              (then
                (local.set $c
                  (i64.add
                    (i64.rem_u (i64.mul (local.get $i) (local.get $j)) (i64.const 997))
                    (i64.add
                      (i64.mul (i64.xor (local.get $i) (local.get $j)) (i64.const 13))
                      (i64.and (call $next_u64) (i64.const 31)))))
                (i64.store $cost_mem
                  (i64.add (local.get $row_base) (i64.shl (local.get $j) (i64.const 3)))
                  (local.get $c))
                (local.set $j (i64.add (local.get $j) (i64.const 1)))
                (br $cj)
              )
            )
          )
          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $ri)
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Core Kuhn-Munkres / Jonker-Volgenant O(n^3) Shortest Augmenting Path Solver
  ;; Returns verified optimal total cost and folds assignment into hash!
  ;; --------------------------------------------------------------------------
  (func $solve_hungarian (param $n i64) (result i64)
    (local $stride i64)
    (local $i i64)
    (local $j i64)
    (local $j0 i64)
    (local $j1 i64)
    (local $i0 i64)
    (local $delta i64)
    (local $cur i64)
    (local $mv i64)
    (local $u_i0 i64)
    (local $row_base i64)
    (local $pj i64)
    (local $off8 i64)
    (local $off4 i64)

    ;; Verification locals
    (local $primal_cost i64)
    (local $dual_sum i64)
    (local $col_assigned i64)
    (local $h i64)

    (local.set $stride (i64.add (local.get $n) (i64.const 1)))

    ;; Zero dual potentials u[0..n], v[0..n], matching p[0..n], trail way[0..n]
    (local.set $j (i64.const 0))
    (loop $zero_lp
      (if (i64.le_u (local.get $j) (local.get $n))
        (then
          (local.set $off8 (i64.shl (local.get $j) (i64.const 3)))
          (local.set $off4 (i64.shl (local.get $j) (i64.const 2)))
          (i64.store $state_mem (i64.add (global.get $OFF_U) (local.get $off8)) (i64.const 0))
          (i64.store $state_mem (i64.add (global.get $OFF_V) (local.get $off8)) (i64.const 0))
          (i32.store $state_mem (i64.add (global.get $OFF_P) (local.get $off4)) (i32.const 0))
          (i32.store $state_mem (i64.add (global.get $OFF_WAY) (local.get $off4)) (i32.const 0))
          (local.set $j (i64.add (local.get $j) (i64.const 1)))
          (br $zero_lp)
        )
      )
    )

    ;; Main O(n^3) augmentation loop: match row i = 1..n one by one
    (local.set $i (i64.const 1))
    (loop $row_loop
      (i64.le_u (local.get $i) (local.get $n))
      (@metadata.code.branch_hint "\01")
      (if
        (then
          ;; p[0] = i; j0 = 0
          (i32.store $state_mem (global.get $OFF_P) (i32.wrap_i64 (local.get $i)))
          (local.set $j0 (i64.const 0))

          ;; Reset minv[0..n] = INF and used[0..n] = 0
          (local.set $j (i64.const 0))
          (loop $init_dijk
            (i64.le_u (local.get $j) (local.get $n))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (i64.store $state_mem (i64.add (global.get $OFF_MINV) (i64.shl (local.get $j) (i64.const 3))) (global.get $INF))
                (i32.store $state_mem (i64.add (global.get $OFF_USED) (i64.shl (local.get $j) (i64.const 2))) (i32.const 0))
                (local.set $j (i64.add (local.get $j) (i64.const 1)))
                (br $init_dijk)
              )
            )
          )

          ;; Dijkstra shortest augmenting path phase
          (loop $dijk_phase
            (i32.store $state_mem (i64.add (global.get $OFF_USED) (i64.shl (local.get $j0) (i64.const 2))) (i32.const 1))
            (local.set $i0 (i64.extend_i32_u (i32.load $state_mem (i64.add (global.get $OFF_P) (i64.shl (local.get $j0) (i64.const 2))))))
            (local.set $delta (global.get $INF))
            (local.set $j1 (i64.const 0))
            (local.set $u_i0 (i64.load $state_mem (i64.add (global.get $OFF_U) (i64.shl (local.get $i0) (i64.const 3)))))
            (local.set $row_base (i64.shl (i64.mul (local.get $i0) (local.get $stride)) (i64.const 3)))

            ;; Relax all unvisited columns j = 1..n
            (local.set $j (i64.const 1))
            (loop $relax_lp
              (i64.le_u (local.get $j) (local.get $n))
              (@metadata.code.branch_hint "\01")
              (if
                (then
                  (local.set $off4 (i64.shl (local.get $j) (i64.const 2)))
                  (i32.eqz (i32.load $state_mem (i64.add (global.get $OFF_USED) (local.get $off4))))
                  (@metadata.code.branch_hint "\01")
                  (if
                    (then
                      (local.set $off8 (i64.shl (local.get $j) (i64.const 3)))
                      ;; reduced cost: cur = C[i0][j] - u[i0] - v[j]
                      (local.set $cur
                        (i64.sub
                          (i64.sub
                            (i64.load $cost_mem (i64.add (local.get $row_base) (local.get $off8)))
                            (local.get $u_i0))
                          (i64.load $state_mem (i64.add (global.get $OFF_V) (local.get $off8)))))
                      (local.set $mv (i64.load $state_mem (i64.add (global.get $OFF_MINV) (local.get $off8))))

                      ;; Slack relaxation (infrequent strict improvement -> hint 0)
                      (i64.lt_s (local.get $cur) (local.get $mv))
                      (@metadata.code.branch_hint "\00")
                      (if
                        (then
                          (local.set $mv (local.get $cur))
                          (i64.store $state_mem (i64.add (global.get $OFF_MINV) (local.get $off8)) (local.get $cur))
                          (i32.store $state_mem (i64.add (global.get $OFF_WAY) (local.get $off4)) (i32.wrap_i64 (local.get $j0)))
                          (global.set $total_relaxations (i64.add (global.get $total_relaxations) (i64.const 1)))
                        )
                      )

                      ;; Track minimum slack column j1 (infrequent strict minimum -> hint 0)
                      (i64.lt_s (local.get $mv) (local.get $delta))
                      (@metadata.code.branch_hint "\00")
                      (if
                        (then
                          (local.set $delta (local.get $mv))
                          (local.set $j1 (local.get $j))
                        )
                      )
                    )
                  )
                  (local.set $j (i64.add (local.get $j) (i64.const 1)))
                  (br $relax_lp)
                )
              )
            )

            ;; Dual potential & slack adjustment pass for j = 0..n
            (local.set $j (i64.const 0))
            (loop $dual_lp
              (i64.le_u (local.get $j) (local.get $n))
              (@metadata.code.branch_hint "\01")
              (if
                (then
                  (local.set $off4 (i64.shl (local.get $j) (i64.const 2)))
                  (local.set $off8 (i64.shl (local.get $j) (i64.const 3)))
                  (i32.load $state_mem (i64.add (global.get $OFF_USED) (local.get $off4)))
                  (@metadata.code.branch_hint "\00")
                  (if
                    (then
                      ;; u[p[j]] += delta; v[j] -= delta
                      (local.set $pj (i64.extend_i32_u (i32.load $state_mem (i64.add (global.get $OFF_P) (local.get $off4)))))
                      (i64.store $state_mem
                        (i64.add (global.get $OFF_U) (i64.shl (local.get $pj) (i64.const 3)))
                        (i64.add (i64.load $state_mem (i64.add (global.get $OFF_U) (i64.shl (local.get $pj) (i64.const 3)))) (local.get $delta)))
                      (i64.store $state_mem
                        (i64.add (global.get $OFF_V) (local.get $off8))
                        (i64.sub (i64.load $state_mem (i64.add (global.get $OFF_V) (local.get $off8))) (local.get $delta)))
                    )
                    (else
                      ;; minv[j] -= delta
                      (i64.store $state_mem
                        (i64.add (global.get $OFF_MINV) (local.get $off8))
                        (i64.sub (i64.load $state_mem (i64.add (global.get $OFF_MINV) (local.get $off8))) (local.get $delta)))
                    )
                  )
                  (local.set $j (i64.add (local.get $j) (i64.const 1)))
                  (br $dual_lp)
                )
              )
            )

            (local.set $j0 (local.get $j1))
            ;; Continue until free column found (p[j0] == 0)
            (i32.ne (i32.load $state_mem (i64.add (global.get $OFF_P) (i64.shl (local.get $j0) (i64.const 2)))) (i32.const 0))
            (@metadata.code.branch_hint "\01")
            (br_if $dijk_phase)
          )

          ;; Augment matching backwards along `way[]` trail until column 0
          (loop $augment_lp
            (local.set $j1 (i64.extend_i32_u (i32.load $state_mem (i64.add (global.get $OFF_WAY) (i64.shl (local.get $j0) (i64.const 2))))))
            (i32.store $state_mem
              (i64.add (global.get $OFF_P) (i64.shl (local.get $j0) (i64.const 2)))
              (i32.load $state_mem (i64.add (global.get $OFF_P) (i64.shl (local.get $j1) (i64.const 2)))))
            (global.set $total_augments (i64.add (global.get $total_augments) (i64.const 1)))
            (local.set $j0 (local.get $j1))
            (i64.ne (local.get $j0) (i64.const 0))
            (@metadata.code.branch_hint "\01")
            (br_if $augment_lp)
          )

          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $row_loop)
        )
      )
    )

    ;; ------------------------------------------------------------------------
    ;; Rigorous Kuhn-Munkres Strong Duality & Permutation Optimality Verification
    ;; ------------------------------------------------------------------------
    (local.set $j (i64.const 1))
    (loop $clr_seen
      (if (i64.le_u (local.get $j) (local.get $n))
        (then
          (i32.store $state_mem (i64.add (global.get $OFF_SEEN) (i64.shl (local.get $j) (i64.const 2))) (i32.const 0))
          (local.set $j (i64.add (local.get $j) (i64.const 1)))
          (br $clr_seen)
        )
      )
    )

    ;; Invert p[col] -> ans[row] and verify bijection
    (local.set $j (i64.const 1))
    (loop $inv_lp
      (if (i64.le_u (local.get $j) (local.get $n))
        (then
          (local.set $i0 (i64.extend_i32_u (i32.load $state_mem (i64.add (global.get $OFF_P) (i64.shl (local.get $j) (i64.const 2))))))
          (if (i32.or (i64.lt_u (local.get $i0) (i64.const 1)) (i64.gt_u (local.get $i0) (local.get $n)))
            (then (unreachable))
          )
          (if (i32.ne (i32.load $state_mem (i64.add (global.get $OFF_SEEN) (i64.shl (local.get $i0) (i64.const 2)))) (i32.const 0))
            (then (unreachable))
          )
          (i32.store $state_mem (i64.add (global.get $OFF_SEEN) (i64.shl (local.get $i0) (i64.const 2))) (i32.const 1))
          (i32.store $state_mem (i64.add (global.get $OFF_ANS) (i64.shl (local.get $i0) (i64.const 2))) (i32.wrap_i64 (local.get $j)))
          (local.set $j (i64.add (local.get $j) (i64.const 1)))
          (br $inv_lp)
        )
      )
    )

    ;; Verify dual feasibility u[i] + v[j] <= C[i][j] across all N^2 entries
    ;; and accumulate primal cost & dual objective sum(u) + sum(v)
    (local.set $primal_cost (i64.const 0))
    (local.set $dual_sum (i64.const 0))
    (local.set $h (i64.const 14695981039346656037))

    (local.set $i (i64.const 1))
    (loop $ver_i
      (if (i64.le_u (local.get $i) (local.get $n))
        (then
          (local.set $u_i0 (i64.load $state_mem (i64.add (global.get $OFF_U) (i64.shl (local.get $i) (i64.const 3)))))
          (local.set $dual_sum
            (i64.add (local.get $dual_sum)
              (i64.add (local.get $u_i0)
                (i64.load $state_mem (i64.add (global.get $OFF_V) (i64.shl (local.get $i) (i64.const 3)))))))
          (local.set $col_assigned (i64.extend_i32_u (i32.load $state_mem (i64.add (global.get $OFF_ANS) (i64.shl (local.get $i) (i64.const 2))))))
          (local.set $primal_cost
            (i64.add (local.get $primal_cost)
              (i64.load $cost_mem (call $cost_addr (local.get $stride) (local.get $i) (local.get $col_assigned)))))
          (local.set $h (call $mix64 (local.get $h) (local.get $col_assigned)))

          (local.set $row_base (i64.shl (i64.mul (local.get $i) (local.get $stride)) (i64.const 3)))
          (local.set $j (i64.const 1))
          (loop $ver_j
            (i64.le_u (local.get $j) (local.get $n))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (local.set $off8 (i64.shl (local.get $j) (i64.const 3)))
                (i64.gt_s
                  (i64.add (local.get $u_i0) (i64.load $state_mem (i64.add (global.get $OFF_V) (local.get $off8))))
                  (i64.load $cost_mem (i64.add (local.get $row_base) (local.get $off8))))
                (@metadata.code.branch_hint "\00")
                (if (then (unreachable)))
                (local.set $j (i64.add (local.get $j) (i64.const 1)))
                (br $ver_j)
              )
            )
          )

          (local.set $i (i64.add (local.get $i) (i64.const 1)))
          (br $ver_i)
        )
      )
    )

    ;; Verify Strong Duality: primal_cost == sum(u) + sum(v) == -v[0]
    (if (i64.ne (local.get $primal_cost) (local.get $dual_sum)) (then (unreachable)))
    (if (i64.ne (local.get $primal_cost) (i64.sub (i64.const 0) (i64.load $state_mem (global.get $OFF_V)))) (then (unreachable)))

    (call $mix64 (local.get $h) (local.get $primal_cost))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)

    ;; Reset all mutable globals for strict idempotency
    (global.set $rng (i64.const 0x4B55484E4D554E4B))
    (global.set $total_augments (i64.const 0))
    (global.set $total_relaxations (i64.const 0))
    (local.set $acc (i64.const 14695981039346656037))

    ;; 1. Dense 80x80 Uniform Random Integer Assignment
    (call $gen_random_matrix (i64.const 80) (i64.const 100000))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hungarian (i64.const 80))))

    ;; 2. Dense 104x104 2D Euclidean Squared-Distance Metric Assignment
    (call $gen_metric_2d_matrix (i64.const 104))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hungarian (i64.const 104))))

    ;; 3. Dense 112x112 High-Degeneracy Small-Range Assignment (costs in [0, 64))
    (call $gen_random_matrix (i64.const 112) (i64.const 64))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hungarian (i64.const 112))))

    ;; 4. Dense 128x128 Structured Adversarial Modular + Perturbed Assignment
    (call $gen_adversarial_matrix (i64.const 128))
    (local.set $acc (call $mix64 (local.get $acc) (call $solve_hungarian (i64.const 128))))

    ;; Fold search telemetry into final 64-bit digest
    (local.set $acc (call $mix64 (local.get $acc) (global.get $total_augments)))
    (local.set $acc (call $mix64 (local.get $acc) (global.get $total_relaxations)))
    (local.get $acc)
  )
)

(module
  ;; ==========================================================================
  ;; floyd-cycle-functional: Functional Graph Rho-Decomposition & Binary Lifting
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - memory64       : 64-bit addressed linear memory (memory i64 48)
  ;;   - tail-call      : return_call for Floyd's tortoise-hare cycle finding
  ;;                      (meet / entry / length) and binary-lifting jump loop
  ;;   - branch-hinting : @metadata.code.branch_hint on hot traversal, bit-test,
  ;;                      and sparse-table loops
  ;;
  ;; Decomposes N=16384 out-degree-1 functional graphs into trees feeding cycles
  ;; (cycle_id, cycle_entry, cycle_offset, dist_to_cycle, cycle_len), constructs
  ;; a 30-level 2^k jump sparse table (covering > 10^9 steps), cross-validates
  ;; Floyd's tortoise-hare cycle invariants, and verifies 65,536 10^9-step
  ;; successor queries between binary lifting and O(1) rho-decomposition.
  ;; ==========================================================================

  ;; 48 pages = 3 MiB of 64-bit linear memory (Wasm 3.0 memory64)
  (memory (export "memory") i64 48)

  ;; Graph dimensions & 64-bit memory layout constants
  (global $N              i32 (i32.const 16384))
  (global $LEVELS         i32 (i32.const 30))

  (global $NEXT_BASE      i64 (i64.const 0))       ;; 16384 * 4 = 65536
  (global $STATE_BASE     i64 (i64.const 65536))   ;; 16384 * 1 = 16384
  (global $PATH_BASE      i64 (i64.const 81920))   ;; 16384 * 4 = 65536
  (global $POS_BASE       i64 (i64.const 147456))  ;; 16384 * 4 = 65536
  (global $CYC_ID_BASE    i64 (i64.const 212992))  ;; 16384 * 4 = 65536
  (global $CYC_LEN_BASE   i64 (i64.const 278528))  ;; 16384 * 4 = 65536
  (global $CYC_START_BASE i64 (i64.const 344064))  ;; 16384 * 4 = 65536
  (global $CYC_NODES_BASE i64 (i64.const 409600))  ;; 16384 * 4 = 65536
  (global $CYC_ENTRY_BASE i64 (i64.const 475136))  ;; 16384 * 4 = 65536
  (global $CYC_OFF_BASE   i64 (i64.const 540672))  ;; 16384 * 4 = 65536
  (global $DIST_BASE      i64 (i64.const 606208))  ;; 16384 * 4 = 65536
  (global $JUMP_BASE      i64 (i64.const 720896))  ;; 30 * 16384 * 4 = 1966080

  ;; Mutable state (reset on every benchmark() invocation)
  (global $rng_state    (mut i64) (i64.const 0))
  (global $num_cycles   (mut i32) (i32.const 0))
  (global $cyc_cursor   (mut i32) (i32.const 0))
  (global $floyd_steps  (mut i64) (i64.const 0))

  ;; --------------------------------------------------------------------------
  ;; SplitMix64 PRNG & 64-bit Mixing
  ;; --------------------------------------------------------------------------
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng_state (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $next_u32 (result i32)
    (i32.wrap_i64 (i64.shr_u (call $next_u64) (i64.const 32)))
  )

  (func $hash_mix (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (i64.add (local.get $v) (i64.const 0x9e3779b97f4a7c15))))
    (i64.mul (i64.rotl (local.get $x) (i64.const 29)) (i64.const 0x94d049bb133111eb))
  )

  ;; --------------------------------------------------------------------------
  ;; Memory64 Array Accessors
  ;; --------------------------------------------------------------------------
  (func $load_i32 (param $base i64) (param $idx i32) (result i32)
    (i32.load (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))))
  )

  (func $store_i32 (param $base i64) (param $idx i32) (param $val i32)
    (i32.store (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))) (local.get $val))
  )

  (func $f_next (param $u i32) (result i32)
    (i32.load (i64.shl (i64.extend_i32_u (local.get $u)) (i64.const 2)))
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-Recursive Floyd's Tortoise-and-Hare Algorithm
  ;; --------------------------------------------------------------------------

  ;; Phase 1: advance tortoise by 1, hare by 2 until tortoise == hare
  (func $floyd_meet (param $tort i32) (param $hare i32) (result i32)
    (local $nt i32)
    (local $nh i32)
    (local.set $nt (call $f_next (local.get $tort)))
    (local.set $nh (call $f_next (call $f_next (local.get $hare))))
    (global.set $floyd_steps (i64.add (global.get $floyd_steps) (i64.const 1)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $nt) (local.get $nh))
      (then (return (local.get $nt)))
    )
    (return_call $floyd_meet (local.get $nt) (local.get $nh))
  )

  ;; Phase 2: find cycle entry vertex and tree distance mu
  (func $floyd_entry (param $a i32) (param $b i32) (param $mu i32) (result i32 i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $a) (local.get $b))
      (then (return (local.get $a) (local.get $mu)))
    )
    (return_call $floyd_entry
      (call $f_next (local.get $a))
      (call $f_next (local.get $b))
      (i32.add (local.get $mu) (i32.const 1)))
  )

  ;; Phase 3: measure exact cycle length lambda starting from entry
  (func $floyd_len (param $entry i32) (param $cur i32) (param $lam i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $cur) (local.get $entry))
      (then (return (local.get $lam)))
    )
    (return_call $floyd_len
      (local.get $entry)
      (call $f_next (local.get $cur))
      (i32.add (local.get $lam) (i32.const 1)))
  )

  ;; --------------------------------------------------------------------------
  ;; Functional Graph Generators (4 distinct topological families)
  ;; --------------------------------------------------------------------------
  (func $build_graph (param $kind i32) (param $seed i64)
    (local $i i32)
    (local $n i32)
    (local $v i32)
    (local $c i32)
    (local $cur i32)
    (local $len i32)
    (local $start i32)
    (local $j i32)
    (local $x i64)

    (global.set $rng_state (local.get $seed))
    (local.set $n (global.get $N))

    ;; Kind 0: Uniform random functional graph (Erdos-Renyi out-degree 1)
    (if (i32.eqz (local.get $kind))
      (then
        (local.set $i (i32.const 0))
        (loop $g0
          (call $store_i32 (global.get $NEXT_BASE) (local.get $i)
                           (i32.and (call $next_u32) (i32.const 16383)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $g0 (i32.lt_u (local.get $i) (local.get $n)))
        )
        (return)
      )
    )

    ;; Kind 1: Structured multi-cycle core (32 cycles) + deep funnel trees
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        (local.set $cur (i32.const 0))
        (local.set $c (i32.const 0))
        (loop $cycs
          (local.set $len (i32.add (i32.const 7) (i32.rem_u (call $next_u32) (i32.const 181))))
          (local.set $start (local.get $cur))
          (local.set $j (i32.const 0))
          (loop $cstep
            (if (i32.lt_u (i32.add (local.get $j) (i32.const 1)) (local.get $len))
              (then
                (call $store_i32 (global.get $NEXT_BASE) (local.get $cur) (i32.add (local.get $cur) (i32.const 1)))
              )
              (else
                (call $store_i32 (global.get $NEXT_BASE) (local.get $cur) (local.get $start))
              )
            )
            (local.set $cur (i32.add (local.get $cur) (i32.const 1)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br_if $cstep (i32.lt_u (local.get $j) (local.get $len)))
          )
          (local.set $c (i32.add (local.get $c) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $cycs (i32.lt_u (local.get $c) (i32.const 32)))
        )
        ;; Remaining nodes form deep trees feeding into earlier vertices [0..cur-1]
        (local.set $i (local.get $cur))
        (loop $trees
          ;; 75% link to recent ancestor (creates deep chains), 25% link anywhere earlier
          (if (i32.and (call $next_u32) (i32.const 3))
            (then
              (local.set $v (i32.sub (local.get $i) (i32.add (i32.const 1) (i32.and (call $next_u32) (i32.const 31)))))
              (if (i32.lt_s (local.get $v) (i32.const 0))
                (then (local.set $v (i32.const 0)))
              )
            )
            (else
              (local.set $v (i32.rem_u (call $next_u32) (local.get $i)))
            )
          )
          (call $store_i32 (global.get $NEXT_BASE) (local.get $i) (local.get $v))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $trees (i32.lt_u (local.get $i) (local.get $n)))
        )
        (return)
      )
    )

    ;; Kind 2: Perturbed bijection (long cycles + self-loops + sparse tree tails)
    (if (i32.eq (local.get $kind) (i32.const 2))
      (then
        ;; Start with affine permutation (i * 4099 + 137) mod N
        (local.set $i (i32.const 0))
        (loop $perm
          (local.set $v (i32.and (i32.add (i32.mul (local.get $i) (i32.const 4099)) (i32.const 137)) (i32.const 16383)))
          (call $store_i32 (global.get $NEXT_BASE) (local.get $i) (local.get $v))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $perm (i32.lt_u (local.get $i) (local.get $n)))
        )
        ;; Perturb 1024 edges to splice cycles and create long tree tails + occasional fixed points
        (local.set $j (i32.const 0))
        (loop $pert
          (local.set $i (i32.and (call $next_u32) (i32.const 16383)))
          (local.set $v (i32.and (call $next_u32) (i32.const 16383)))
          (if (i32.eqz (i32.and (local.get $j) (i32.const 63)))
            (then (local.set $v (local.get $i))) ;; self-loop (cycle len 1)
          )
          (call $store_i32 (global.get $NEXT_BASE) (local.get $i) (local.get $v))
          (local.set $j (i32.add (local.get $j) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $pert (i32.lt_u (local.get $j) (i32.const 1024)))
        )
        (return)
      )
    )

    ;; Kind 3: Pollard-rho quadratic map f(x) = (x^2 + 3*x + 17) xor (x >> 5) mod N
    (local.set $i (i32.const 0))
    (loop $quad
      (local.set $x (i64.extend_i32_u (local.get $i)))
      (local.set $v
        (i32.and
          (i32.wrap_i64
            (i64.xor
              (i64.add (i64.mul (local.get $x) (local.get $x))
                       (i64.add (i64.mul (local.get $x) (i64.const 3)) (i64.const 17)))
              (i64.shr_u (local.get $x) (i64.const 5))))
          (i32.const 16383)))
      (call $store_i32 (global.get $NEXT_BASE) (local.get $i) (local.get $v))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $quad (i32.lt_u (local.get $i) (local.get $n)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Complete O(N) Functional Graph Rho-Decomposition
  ;; Computes for every vertex u in 0..N-1:
  ;;   cycle_id[u], cycle_entry[u], cycle_offset[u], dist_to_cycle[u]
  ;; And for every cycle cid:
  ;;   cycle_start[cid], cycle_len[cid], cycle_nodes[start..start+len-1]
  ;; --------------------------------------------------------------------------
  (func $decompose_rho
    (local $n i32)
    (local $s i32)
    (local $u i32)
    (local $st i32)
    (local $sp i32)
    (local $cyc_pos i32)
    (local $cid i32)
    (local $clen i32)
    (local $cstart i32)
    (local $k i32)
    (local $node i32)
    (local $entry i32)
    (local $off i32)
    (local $dist i32)

    (local.set $n (global.get $N))
    (global.set $num_cycles (i32.const 0))
    (global.set $cyc_cursor (i32.const 0))
    (memory.fill (global.get $STATE_BASE) (i32.const 0) (i64.extend_i32_u (local.get $n)))

    (local.set $s (i32.const 0))
    (loop $vloop
      (local.set $st (i32.load8_u (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $s)))))
      (@metadata.code.branch_hint "\00")
      (if (i32.eqz (local.get $st))
        (then
          ;; Walk forward along next[] until hitting visiting (1) or done (2)
          (local.set $sp (i32.const 0))
          (local.set $u (local.get $s))
          (loop $walk
            (i32.store8 (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $u))) (i32.const 1))
            (call $store_i32 (global.get $PATH_BASE) (local.get $sp) (local.get $u))
            (call $store_i32 (global.get $POS_BASE) (local.get $u) (local.get $sp))
            (local.set $sp (i32.add (local.get $sp) (i32.const 1)))
            (local.set $u (call $f_next (local.get $u)))
            (local.set $st (i32.load8_u (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $u)))))
            (@metadata.code.branch_hint "\01")
            (br_if $walk (i32.eqz (local.get $st)))
          )

          (if (i32.eq (local.get $st) (i32.const 1))
            (then
              ;; Discovered a brand new cycle starting at path[pos[u] .. sp-1]
              (local.set $cyc_pos (call $load_i32 (global.get $POS_BASE) (local.get $u)))
              (local.set $cid (global.get $num_cycles))
              (global.set $num_cycles (i32.add (local.get $cid) (i32.const 1)))
              (local.set $clen (i32.sub (local.get $sp) (local.get $cyc_pos)))
              (local.set $cstart (global.get $cyc_cursor))
              (global.set $cyc_cursor (i32.add (local.get $cstart) (local.get $clen)))

              (call $store_i32 (global.get $CYC_START_BASE) (local.get $cid) (local.get $cstart))
              (call $store_i32 (global.get $CYC_LEN_BASE) (local.get $cid) (local.get $clen))

              ;; Populate all vertices on the cycle
              (local.set $k (i32.const 0))
              (loop $mark_cyc
                (local.set $node (call $load_i32 (global.get $PATH_BASE) (i32.add (local.get $cyc_pos) (local.get $k))))
                (call $store_i32 (global.get $CYC_NODES_BASE) (i32.add (local.get $cstart) (local.get $k)) (local.get $node))
                (call $store_i32 (global.get $CYC_ID_BASE) (local.get $node) (local.get $cid))
                (call $store_i32 (global.get $CYC_ENTRY_BASE) (local.get $node) (local.get $node))
                (call $store_i32 (global.get $CYC_OFF_BASE) (local.get $node) (local.get $k))
                (call $store_i32 (global.get $DIST_BASE) (local.get $node) (i32.const 0))
                (i32.store8 (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $node))) (i32.const 2))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (@metadata.code.branch_hint "\01")
                (br_if $mark_cyc (i32.lt_u (local.get $k) (local.get $clen)))
              )

              ;; Unwind tree tail path[cyc_pos - 1 .. 0] feeding into cycle vertex u (offset 0)
              (local.set $entry (local.get $u))
              (local.set $off (i32.const 0))
              (local.set $dist (i32.const 0))
              (local.set $k (local.get $cyc_pos))
              (block $tail_done
                (loop $mark_tail
                  (@metadata.code.branch_hint "\00")
                  (br_if $tail_done (i32.eqz (local.get $k)))
                  (local.set $k (i32.sub (local.get $k) (i32.const 1)))
                  (local.set $dist (i32.add (local.get $dist) (i32.const 1)))
                  (local.set $node (call $load_i32 (global.get $PATH_BASE) (local.get $k)))
                  (call $store_i32 (global.get $CYC_ID_BASE) (local.get $node) (local.get $cid))
                  (call $store_i32 (global.get $CYC_ENTRY_BASE) (local.get $node) (local.get $entry))
                  (call $store_i32 (global.get $CYC_OFF_BASE) (local.get $node) (local.get $off))
                  (call $store_i32 (global.get $DIST_BASE) (local.get $node) (local.get $dist))
                  (i32.store8 (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $node))) (i32.const 2))
                  (br $mark_tail)
                )
              )
            )
            (else
              ;; Hit already-decomposed vertex u: inherit cycle_id, entry, offset, dist+1
              (local.set $cid (call $load_i32 (global.get $CYC_ID_BASE) (local.get $u)))
              (local.set $entry (call $load_i32 (global.get $CYC_ENTRY_BASE) (local.get $u)))
              (local.set $off (call $load_i32 (global.get $CYC_OFF_BASE) (local.get $u)))
              (local.set $dist (call $load_i32 (global.get $DIST_BASE) (local.get $u)))
              (local.set $k (local.get $sp))
              (block $inherit_done
                (loop $inherit_tail
                  (@metadata.code.branch_hint "\00")
                  (br_if $inherit_done (i32.eqz (local.get $k)))
                  (local.set $k (i32.sub (local.get $k) (i32.const 1)))
                  (local.set $dist (i32.add (local.get $dist) (i32.const 1)))
                  (local.set $node (call $load_i32 (global.get $PATH_BASE) (local.get $k)))
                  (call $store_i32 (global.get $CYC_ID_BASE) (local.get $node) (local.get $cid))
                  (call $store_i32 (global.get $CYC_ENTRY_BASE) (local.get $node) (local.get $entry))
                  (call $store_i32 (global.get $CYC_OFF_BASE) (local.get $node) (local.get $off))
                  (call $store_i32 (global.get $DIST_BASE) (local.get $node) (local.get $dist))
                  (i32.store8 (i64.add (global.get $STATE_BASE) (i64.extend_i32_u (local.get $node))) (i32.const 2))
                  (br $inherit_tail)
                )
              )
            )
          )
        )
      )
      (local.set $s (i32.add (local.get $s) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $vloop (i32.lt_u (local.get $s) (local.get $n)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Build 30-Level 2^k Binary Lifting Sparse Table in Memory64
  ;;   jump[0][u] = next[u]
  ;;   jump[k][u] = jump[k-1][jump[k-1][u]]   (k = 1 .. 29)
  ;; --------------------------------------------------------------------------
  (func $build_jump_table
    (local $k i32)
    (local $u i32)
    (local $n i32)
    (local $row_bytes i64)
    (local $prev_row i64)
    (local $cur_row i64)
    (local $mid i32)
    (local $dst i32)

    (local.set $n (global.get $N))
    (local.set $row_bytes (i64.shl (i64.extend_i32_u (local.get $n)) (i64.const 2)))

    ;; Level 0 = copy of NEXT_BASE
    (memory.copy (global.get $JUMP_BASE) (global.get $NEXT_BASE) (local.get $row_bytes))

    (local.set $k (i32.const 1))
    (loop $kloop
      (local.set $prev_row (i64.add (global.get $JUMP_BASE)
                                    (i64.mul (i64.extend_i32_u (i32.sub (local.get $k) (i32.const 1)))
                                             (local.get $row_bytes))))
      (local.set $cur_row (i64.add (local.get $prev_row) (local.get $row_bytes)))
      (local.set $u (i32.const 0))
      (loop $uloop
        (local.set $mid (i32.load (i64.add (local.get $prev_row) (i64.shl (i64.extend_i32_u (local.get $u)) (i64.const 2)))))
        (local.set $dst (i32.load (i64.add (local.get $prev_row) (i64.shl (i64.extend_i32_u (local.get $mid)) (i64.const 2)))))
        (i32.store (i64.add (local.get $cur_row) (i64.shl (i64.extend_i32_u (local.get $u)) (i64.const 2))) (local.get $dst))
        (local.set $u (i32.add (local.get $u) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $uloop (i32.lt_u (local.get $u) (local.get $n)))
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $kloop (i32.lt_u (local.get $k) (global.get $LEVELS)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-Recursive Binary Lifting Query: f^steps(u) using 2^k sparse table
  ;; (uses ctz to jump directly to next set bit and tail-calls itself)
  ;; --------------------------------------------------------------------------
  (func $lift_query (param $u i32) (param $steps i32) (result i32)
    (local $bit i32)
    (local $row_off i64)
    (local $next_u i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $steps))
      (then (return (local.get $u)))
    )
    (local.set $bit (i32.ctz (local.get $steps)))
    (local.set $row_off (i64.add (global.get $JUMP_BASE)
                                 (i64.shl (i64.extend_i32_u (local.get $bit)) (i64.const 16))))
    (local.set $next_u (i32.load (i64.add (local.get $row_off)
                                          (i64.shl (i64.extend_i32_u (local.get $u)) (i64.const 2)))))
    (return_call $lift_query
      (local.get $next_u)
      (i32.and (local.get $steps) (i32.sub (local.get $steps) (i32.const 1))))
  )

  ;; --------------------------------------------------------------------------
  ;; O(1) Rho-Decomposition Query (falls back to tree lifting if steps < dist)
  ;; --------------------------------------------------------------------------
  (func $rho_query (param $u i32) (param $steps i32) (result i32)
    (local $d i32)
    (local $cid i32)
    (local $clen i32)
    (local $cstart i32)
    (local $off i32)
    (local $rem i32)

    (local.set $d (call $load_i32 (global.get $DIST_BASE) (local.get $u)))
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_u (local.get $steps) (local.get $d))
      (then (return_call $lift_query (local.get $u) (local.get $steps)))
    )
    (local.set $cid (call $load_i32 (global.get $CYC_ID_BASE) (local.get $u)))
    (local.set $clen (call $load_i32 (global.get $CYC_LEN_BASE) (local.get $cid)))
    (local.set $cstart (call $load_i32 (global.get $CYC_START_BASE) (local.get $cid)))
    (local.set $off (call $load_i32 (global.get $CYC_OFF_BASE) (local.get $u)))
    ;; (off + (steps - d)) % clen using i64 to avoid any 32-bit overflow
    (local.set $rem
      (i32.wrap_i64
        (i64.rem_u
          (i64.add (i64.extend_i32_u (local.get $off))
                   (i64.extend_i32_u (i32.sub (local.get $steps) (local.get $d))))
          (i64.extend_i32_u (local.get $clen)))))
    (call $load_i32 (global.get $CYC_NODES_BASE) (i32.add (local.get $cstart) (local.get $rem)))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entrypoint: pure, deterministic, idempotent
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $g i32)
    (local $q i32)
    (local $u i32)
    (local $steps i32)
    (local $ans_lift i32)
    (local $ans_rho i32)
    (local $meet i32)
    (local $entry i32)
    (local $mu i32)
    (local $lam i32)
    (local $cid i32)
    (local $hash i64)

    (global.set $floyd_steps (i64.const 0))
    (local.set $hash (i64.const 0xcbf29ce484222325))

    ;; Process 4 distinct 16384-node functional graphs
    (local.set $g (i32.const 0))
    (loop $gloop
      (call $build_graph (local.get $g)
        (i64.add (i64.const 0x3141592653589793)
                 (i64.mul (i64.extend_i32_u (local.get $g)) (i64.const 0x9e3779b97f4a7c15))))

      ;; 1. Full O(N) rho-decomposition
      (call $decompose_rho)

      ;; 2. Build 30-level binary lifting table (2^0 .. 2^29)
      (call $build_jump_table)

      ;; Mix cycle count into hash
      (local.set $hash (call $hash_mix (local.get $hash) (i64.extend_i32_u (global.get $num_cycles))))

      ;; 3. Run Floyd's tortoise-hare on 128 sampled vertices and cross-check against rho-decomp
      (local.set $q (i32.const 0))
      (loop $floyd_loop
        (local.set $u (i32.and (call $next_u32) (i32.const 16383)))
        (local.set $meet (call $floyd_meet (local.get $u) (local.get $u)))
        (call $floyd_entry (local.get $u) (local.get $meet) (i32.const 0))
        (local.set $mu)
        (local.set $entry)
        (local.set $lam (call $floyd_len (local.get $entry) (call $f_next (local.get $entry)) (i32.const 1)))

        ;; Assert exact agreement between Floyd's algorithm and O(N) rho-decomposition
        (local.set $cid (call $load_i32 (global.get $CYC_ID_BASE) (local.get $u)))
        (@metadata.code.branch_hint "\00")
        (if (i32.or
              (i32.ne (local.get $entry) (call $load_i32 (global.get $CYC_ENTRY_BASE) (local.get $u)))
              (i32.or
                (i32.ne (local.get $mu) (call $load_i32 (global.get $DIST_BASE) (local.get $u)))
                (i32.ne (local.get $lam) (call $load_i32 (global.get $CYC_LEN_BASE) (local.get $cid)))))
          (then (unreachable))
        )

        (local.set $hash (call $hash_mix (local.get $hash)
          (i64.or (i64.shl (i64.extend_i32_u (local.get $entry)) (i64.const 32))
                  (i64.or (i64.shl (i64.extend_i32_u (local.get $mu)) (i64.const 16))
                          (i64.extend_i32_u (local.get $lam))))))

        (local.set $q (i32.add (local.get $q) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $floyd_loop (i32.lt_u (local.get $q) (i32.const 128)))
      )

      ;; 4. Answer 16,384 10^9-step successor queries via BOTH binary lifting & rho-decomp
      (local.set $q (i32.const 0))
      (loop $qloop
        (local.set $u (i32.and (call $next_u32) (i32.const 16383)))
        ;; Mix exact 10^9, near-10^9, and short tree-interior step queries
        (if (i32.eqz (i32.and (local.get $q) (i32.const 7)))
          (then (local.set $steps (i32.and (call $next_u32) (i32.const 511))))
          (else
            (if (i32.eq (i32.and (local.get $q) (i32.const 7)) (i32.const 1))
              (then (local.set $steps (i32.const 1000000000)))
              (else (local.set $steps (i32.add (i32.const 900000000) (i32.rem_u (call $next_u32) (i32.const 173741824)))))
            )
          )
        )

        (local.set $ans_lift (call $lift_query (local.get $u) (local.get $steps)))
        (local.set $ans_rho  (call $rho_query  (local.get $u) (local.get $steps)))

        ;; Trap if binary lifting and O(1) rho-decomposition ever disagree
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $ans_lift) (local.get $ans_rho))
          (then (unreachable))
        )

        (local.set $hash (call $hash_mix (local.get $hash) (i64.extend_i32_u (local.get $ans_lift))))

        (local.set $q (i32.add (local.get $q) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $qloop (i32.lt_u (local.get $q) (i32.const 16384)))
      )

      (local.set $g (i32.add (local.get $g) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $gloop (i32.lt_u (local.get $g) (i32.const 4)))
    )

    (call $hash_mix (local.get $hash) (global.get $floyd_steps))
  )
)

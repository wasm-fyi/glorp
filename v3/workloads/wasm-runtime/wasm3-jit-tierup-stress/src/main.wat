(module
  ;; ==========================================================================
  ;; Combined Wasm 3.0 Hot-Loop Tier-Up Mega Stress Benchmark
  ;;
  ;; Fuses ALL 8 Wasm 3.0 features inside hot compute & graph-traversal loops:
  ;;   1. GC `rec` graph hierarchy (`sub`, `sub final`, `struct`, `array`, `i31`)
  ;;   2. Typed function references (`call_ref`, `ref.func`, typed tables)
  ;;   3. Tail calls (`return_call`, `return_call_ref`) for O(1)-stack graph walks
  ;;   4. Exceptions (`tag`, `throw`, `throw_ref`, `try_table` catch/catch_ref/catch_all)
  ;;   5. Multi-memory (`$mem_vec` primary vector store + `$mem_aux` scratch/audit)
  ;;   6. Relaxed-SIMD (`i32x4.relaxed_dot_i8x16_i7x16_add_s`, `i8x16.relaxed_swizzle`,
  ;;      `i8x16.relaxed_laneselect`, `f32x4.relaxed_madd`, `f32x4.relaxed_nmadd`,
  ;;      `i32x4.relaxed_trunc_f32x4_s`) on strictly deterministic in-range inputs
  ;;   7. Branch hinting (`@metadata.code.branch_hint`) on hot vs cold fault paths
  ;;   8. Extended constant expressions for arena/table layout & hash constants
  ;; ==========================================================================

  (rec
    ;; Typed relaxed-SIMD kernel signature: (off0, off1, iters, salt) -> digest
    (type $kernel_fn (func (param $off0 i32) (param $off1 i32) (param $iters i32) (param $salt i32) (result i32)))

    ;; Mutually recursive GC graph types
    (type $edge (struct
      (field $dst (mut (ref null $gnode)))
      (field $weight (ref i31))
      (field $kernel (ref $kernel_fn))
    ))

    (type $edge_arr (array (mut (ref null $edge))))
    (type $node_arr (array (mut (ref null $gnode))))

    ;; Open base GC graph node
    (type $gnode (sub (struct
      (field $id i32)
      (field $vec_off i32)
      (field $energy (mut i32))
      (field $visits (mut i32))
      (field $edges (ref $edge_arr))
    )))

    ;; Compute node: executes weighted relaxed-SIMD kernel and updates state
    (type $compute_node (sub final $gnode (struct
      (field $id i32)
      (field $vec_off i32)
      (field $energy (mut i32))
      (field $visits (mut i32))
      (field $edges (ref $edge_arr))
      (field $bias i32)
      (field $iters i32)
    )))

    ;; Guard node: validates invariants & throws exceptions on energy anomalies
    (type $guard_node (sub final $gnode (struct
      (field $id i32)
      (field $vec_off i32)
      (field $energy (mut i32))
      (field $visits (mut i32))
      (field $edges (ref $edge_arr))
      (field $threshold i32)
      (field $code i32)
    )))

    ;; Router node: cross-copies dual-memory tiles & selects edge dynamically
    (type $router_node (sub final $gnode (struct
      (field $id i32)
      (field $vec_off i32)
      (field $energy (mut i32))
      (field $visits (mut i32))
      (field $edges (ref $edge_arr))
      (field $alt_off i32)
      (field $tile_bytes i32)
    )))

    ;; Tail-recursive walker function reference
    (type $walk_fn (func
      (param $node (ref $gnode))
      (param $steps i32)
      (param $acc i64)
      (param $rng i32)
      (result i64)
    ))
  )

  ;; Exception tags
  (tag $guard_fault (param i32 i32))    ;; (node_id, energy)
  (tag $overflow_fault (param i32))     ;; (fault_code)

  ;; Multi-Memory:
  ;;   $mem_vec (mem 0, 2 pages = 128 KiB): quantized i8/f32 feature vectors & LUTs
  ;;   $mem_aux (mem 1, 2 pages = 128 KiB): scratch tiles, audit log & per-node histograms
  (memory $mem_vec 2)
  (memory $mem_aux 2)

  ;; Extended Constant Expressions (Wasm 3.0)
  (global $NUM_NODES i32
    (i32.mul (i32.const 16) (i32.const 16))) ;; 256 nodes
  (global $VEC_STRIDE i32
    (i32.mul (i32.const 16) (i32.const 16))) ;; 256 bytes per node vector tile (64 KiB total)
  (global $F32_BASE i32
    (i32.mul (i32.const 256) (i32.const 256))) ;; 0x10000 = 64 KiB offset in $mem_vec for exact f32 tiles
  (global $AUX_HIST_OFF i32
    (i32.add (i32.mul (i32.const 256) (i32.const 256)) (i32.const 0))) ;; 0x10000 in $mem_aux
  (global $AUX_LOG_OFF i32
    (i32.add (i32.mul (i32.const 256) (i32.const 256)) (i32.mul (i32.const 256) (i32.const 8)))) ;; 0x10800 in $mem_aux
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 0x10000000000) (i64.const 1)) (i64.const 0x1b3)))

  ;; Mutable counters (reset at start of benchmark())
  (global $g_faults_guard (mut i32) (i32.const 0))
  (global $g_faults_overflow (mut i32) (i32.const 0))
  (global $g_log_cursor (mut i32) (i32.const 0))

  ;; Typed function reference tables
  (table $kernels 4 (ref null $kernel_fn))
  (elem (table $kernels) (i32.const 0) (ref null $kernel_fn)
    (ref.func $kern_dot_i8)
    (ref.func $kern_swizzle_mix)
    (ref.func $kern_fma_f32)
    (ref.func $kern_dual_mem_blend)
  )

  (table $walkers 2 (ref null $walk_fn))
  (elem (table $walkers) (i32.const 0) (ref null $walk_fn)
    (ref.func $walk_step)
    (ref.func $walk_boost)
  )

  ;; ==========================================================================
  ;; Helpers: Deterministic PRNG & 64-bit mixer
  ;; ==========================================================================
  (func $lcg (param $x i32) (result i32)
    (i32.add (i32.mul (local.get $x) (i32.const 1664525)) (i32.const 1013904223))
  )

  (func $mix64 (param $acc i64) (param $v i64) (result i64)
    (local $h i64)
    (local.set $h (i64.mul (i64.xor (local.get $acc) (local.get $v)) (global.get $FNV_PRIME)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31)))
  )

  (func $hsum_i32x4 (param $v v128) (result i32)
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $v)) (i32x4.extract_lane 1 (local.get $v)))
      (i32.add (i32x4.extract_lane 2 (local.get $v)) (i32x4.extract_lane 3 (local.get $v))))
  )

  ;; ==========================================================================
  ;; 4 Relaxed-SIMD + Multi-Memory Hot-Loop Kernels (100% Deterministic)
  ;; ==========================================================================

  ;; Kernel 0: Quantized int8x7 dot-product accumulation across $mem_vec & $mem_aux
  ;; All bytes in $mem_vec/$mem_aux tile are strictly in [0, 63], so i7x16 dot is
  ;; 100% bit-identical across all architectures (ARM64/x86) and engines (V8/Wasmtime).
  (func $kern_dot_i8 (type $kernel_fn)
    (param $off0 i32) (param $off1 i32) (param $iters i32) (param $salt i32) (result i32)
    (local $i i32)
    (local $acc v128)
    (local $a v128)
    (local $b v128)
    (local $pos i32)

    (local.set $acc (i32x4.splat (local.get $salt)))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $pos (i32.shl (i32.and (local.get $i) (i32.const 15)) (i32.const 4)))
      (local.set $a (v128.load $mem_vec (i32.add (local.get $off0) (local.get $pos))))
      (local.set $b (v128.load $mem_aux (i32.add (local.get $off1) (local.get $pos))))
      (local.set $acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $a) (local.get $b) (local.get $acc)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $i) (local.get $iters)))
    )
    (call $hsum_i32x4 (local.get $acc))
  )

  ;; Kernel 1: Relaxed swizzle + relaxed laneselect byte permutation filter
  ;; Swizzle indices are masked to [0, 15] and lane masks are exact 0x00/0xFF via i8x16.gt_s
  (func $kern_swizzle_mix (type $kernel_fn)
    (param $off0 i32) (param $off1 i32) (param $iters i32) (param $salt i32) (result i32)
    (local $i i32)
    (local $pos i32)
    (local $tbl v128)
    (local $idx v128)
    (local $swz v128)
    (local $mask v128)
    (local $sel v128)
    (local $acc v128)
    (local $mask15 v128)
    (local $thresh v128)

    (local.set $mask15 (i8x16.splat (i32.const 15)))
    (local.set $thresh (i8x16.splat (i32.const 31)))
    (local.set $acc (i32x4.splat (local.get $salt)))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $pos (i32.shl (i32.and (local.get $i) (i32.const 15)) (i32.const 4)))
      (local.set $tbl (v128.load $mem_vec (i32.add (local.get $off0) (local.get $pos))))
      (local.set $idx (v128.and (v128.load $mem_aux (i32.add (local.get $off1) (local.get $pos))) (local.get $mask15)))
      (local.set $swz (i8x16.relaxed_swizzle (local.get $tbl) (local.get $idx)))
      ;; Exact 0x00 / 0xFF lane mask for deterministic relaxed_laneselect
      (local.set $mask (i8x16.gt_s (local.get $tbl) (local.get $thresh)))
      (local.set $sel (i8x16.relaxed_laneselect (local.get $swz) (local.get $tbl) (local.get $mask)))
      (local.set $acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $sel) (local.get $tbl) (local.get $acc)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $i) (local.get $iters)))
    )
    (call $hsum_i32x4 (local.get $acc))
  )

  ;; Kernel 2: Exact integer-valued f32 relaxed FMA/FNMA + relaxed trunc
  ;; Inputs in $F32_BASE region are exact integers in [-8.0, +7.0] so a*b+c is
  ;; strictly exact in 24-bit IEEE-754 mantissa (no rounding difference between
  ;; fused FMA and unfused mul+add across any CPU or JIT backend!).
  (func $kern_fma_f32 (type $kernel_fn)
    (param $off0 i32) (param $off1 i32) (param $iters i32) (param $salt i32) (result i32)
    (local $i i32)
    (local $pos0 i32)
    (local $pos1 i32)
    (local $a v128)
    (local $b v128)
    (local $c v128)
    (local $acc_f v128)
    (local $acc_i i32)

    (local.set $acc_f (f32x4.splat (f32.const 0.0)))
    (local.set $acc_i (local.get $salt))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $pos0 (i32.add (global.get $F32_BASE)
        (i32.and (i32.add (local.get $off0) (i32.shl (local.get $i) (i32.const 4))) (i32.const 0x3FF0))))
      (local.set $pos1 (i32.add (global.get $F32_BASE)
        (i32.and (i32.add (local.get $off1) (i32.shl (local.get $i) (i32.const 4))) (i32.const 0x3FF0))))
      (local.set $a (v128.load $mem_vec (local.get $pos0)))
      (local.set $b (v128.load $mem_vec (local.get $pos1)))
      ;; Alternate madd / nmadd to keep accumulator strictly bounded & exact
      (if (i32.and (local.get $i) (i32.const 1))
        (then
          (local.set $acc_f (f32x4.relaxed_nmadd (local.get $a) (local.get $b) (local.get $acc_f)))
        )
        (else
          (local.set $acc_f (f32x4.relaxed_madd (local.get $a) (local.get $b) (local.get $acc_f)))
        )
      )
      ;; Periodically fold & reset to keep exact integer range well below 2^20
      (@metadata.code.branch_hint "\00")
      (if (i32.eq (i32.and (local.get $i) (i32.const 7)) (i32.const 7))
        (then
          (local.set $acc_i (i32.xor (local.get $acc_i) (call $hsum_i32x4 (i32x4.relaxed_trunc_f32x4_s (local.get $acc_f)))))
          (local.set $acc_f (f32x4.splat (f32.const 0.0)))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $i) (local.get $iters)))
    )
    (i32.add (local.get $acc_i) (call $hsum_i32x4 (i32x4.relaxed_trunc_f32x4_s (local.get $acc_f))))
  )

  ;; Kernel 3: Dual-memory read/blend/writeback with relaxed swizzle & dot
  (func $kern_dual_mem_blend (type $kernel_fn)
    (param $off0 i32) (param $off1 i32) (param $iters i32) (param $salt i32) (result i32)
    (local $i i32)
    (local $pos i32)
    (local $v0 v128)
    (local $v1 v128)
    (local $idx v128)
    (local $blended v128)
    (local $acc v128)
    (local $m15 v128)
    (local $m63 v128)

    (local.set $m15 (i8x16.splat (i32.const 15)))
    (local.set $m63 (i8x16.splat (i32.const 63)))
    (local.set $acc (i32x4.splat (local.get $salt)))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $pos (i32.shl (i32.and (local.get $i) (i32.const 15)) (i32.const 4)))
      (local.set $v0 (v128.load $mem_vec (i32.add (local.get $off0) (local.get $pos))))
      (local.set $v1 (v128.load $mem_aux (i32.add (local.get $off1) (local.get $pos))))
      (local.set $idx (v128.and (local.get $v1) (local.get $m15)))
      ;; Keep blended bytes in [0, 63] for deterministic subsequent i7x16 dots
      (local.set $blended
        (v128.and
          (i8x16.add (i8x16.relaxed_swizzle (local.get $v0) (local.get $idx)) (i8x16.splat (i32.const 3)))
          (local.get $m63)))
      (v128.store $mem_aux (i32.add (local.get $off1) (local.get $pos)) (local.get $blended))
      (local.set $acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $blended) (local.get $v0) (local.get $acc)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $lp (i32.lt_u (local.get $i) (local.get $iters)))
    )
    (call $hsum_i32x4 (local.get $acc))
  )

  ;; ==========================================================================
  ;; Guard Check Helper (may throw $guard_fault or $overflow_fault)
  ;; ==========================================================================
  (func $check_guard (param $gn (ref $guard_node)) (param $sample i32) (result i32)
    (local $energy i32)
    (local $thresh i32)
    (local.set $energy (i32.add (struct.get $guard_node $energy (local.get $gn)) (i32.and (local.get $sample) (i32.const 0xFF))))
    (struct.set $guard_node $energy (local.get $gn) (local.get $energy))
    (local.set $thresh (struct.get $guard_node $threshold (local.get $gn)))

    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $energy) (i32.shl (local.get $thresh) (i32.const 1)))
      (then
        (struct.set $guard_node $energy (local.get $gn) (i32.shr_u (local.get $thresh) (i32.const 1)))
        (throw $overflow_fault (struct.get $guard_node $code (local.get $gn)))
      )
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $energy) (local.get $thresh))
      (then
        (struct.set $guard_node $energy (local.get $gn) (i32.sub (local.get $energy) (local.get $thresh)))
        (throw $guard_fault (struct.get $guard_node $id (local.get $gn)) (local.get $energy))
      )
    )
    (local.get $energy)
  )

  ;; Record fault entry in $mem_aux audit ring buffer
  (func $log_fault (param $kind i32) (param $v0 i32) (param $v1 i32)
    (local $slot i32)
    (local $addr i32)
    (local.set $slot (i32.and (global.get $g_log_cursor) (i32.const 1023)))
    (global.set $g_log_cursor (i32.add (global.get $g_log_cursor) (i32.const 1)))
    (local.set $addr (i32.add (global.get $AUX_LOG_OFF) (i32.mul (local.get $slot) (i32.const 12))))
    (i32.store $mem_aux (local.get $addr) (local.get $kind))
    (i32.store $mem_aux (i32.add (local.get $addr) (i32.const 4)) (local.get $v0))
    (i32.store $mem_aux (i32.add (local.get $addr) (i32.const 8)) (local.get $v1))
  )

  ;; ==========================================================================
  ;; Mutually Tail-Recursive Hot-Loop Graph Walkers (O(1) stack)
  ;; ==========================================================================

  ;; Primary walker: executes hot inner burst of 8 hops, then tail-calls next
  ;; walker via `return_call` or `return_call_ref`!
  (func $walk_step (type $walk_fn)
    (param $node (ref $gnode)) (param $steps i32) (param $acc i64) (param $rng i32) (result i64)
    (local $cur (ref $gnode))
    (local $burst i32)
    (local $edges (ref $edge_arr))
    (local $eidx i32)
    (local $edge (ref $edge))
    (local $dst (ref $gnode))
    (local $w i32)
    (local $kres i32)
    (local $cn (ref $compute_node))
    (local $gn (ref $guard_node))
    (local $rn (ref $router_node))
    (local $hist_addr i32)
    (local $fault_id i32)
    (local $fault_en i32)
    (local $ov_code i32)
    (local $exn exnref)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $steps) (i32.const 0))
      (then (return (local.get $acc)))
    )

    (local.set $cur (local.get $node))
    (local.set $burst (select (local.get $steps) (i32.const 8) (i32.lt_s (local.get $steps) (i32.const 8))))

    ;; Hot inner burst loop (triggers OSR & optimizing tier-up!)
    (loop $hot
      ;; Increment per-node visit counter on GC struct + $mem_aux histogram
      (struct.set $gnode $visits (local.get $cur)
        (i32.add (struct.get $gnode $visits (local.get $cur)) (i32.const 1)))
      (local.set $hist_addr
        (i32.add (global.get $AUX_HIST_OFF)
          (i32.shl (struct.get $gnode $id (local.get $cur)) (i32.const 2))))
      (i32.store $mem_aux (local.get $hist_addr)
        (i32.add (i32.load $mem_aux (local.get $hist_addr)) (i32.const 1)))

      ;; Advance PRNG and pick outgoing GC edge
      (local.set $rng (call $lcg (local.get $rng)))
      (local.set $edges (struct.get $gnode $edges (local.get $cur)))
      (local.set $eidx (i32.and (i32.shr_u (local.get $rng) (i32.const 28)) (i32.const 3)))
      (local.set $edge (ref.as_non_null (array.get $edge_arr (local.get $edges) (local.get $eidx))))
      (local.set $dst (ref.as_non_null (struct.get $edge $dst (local.get $edge))))
      (local.set $w (i31.get_s (struct.get $edge $weight (local.get $edge))))

      ;; Dynamic GC subtype dispatch across $compute_node, $guard_node, $router_node
      (@metadata.code.branch_hint "\01")
      (if (ref.test (ref $compute_node) (local.get $cur))
        (then
          (local.set $cn (ref.cast (ref $compute_node) (local.get $cur)))
          ;; Invoke edge's typed relaxed-SIMD kernel via `call_ref $kernel_fn`
          (local.set $kres
            (call_ref $kernel_fn
              (struct.get $compute_node $vec_off (local.get $cn))
              (struct.get $gnode $vec_off (local.get $dst))
              (struct.get $compute_node $iters (local.get $cn))
              (i32.add (struct.get $compute_node $bias (local.get $cn)) (local.get $w))
              (struct.get $edge $kernel (local.get $edge))))
          (struct.set $compute_node $energy (local.get $cn)
            (i32.xor (struct.get $compute_node $energy (local.get $cn)) (local.get $kres)))
          (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $kres))))
        )
        (else
          (if (ref.test (ref $guard_node) (local.get $cur))
            (then
              (local.set $gn (ref.cast (ref $guard_node) (local.get $cur)))
              ;; Nested try_table with catch, catch_ref + throw_ref rethrow into catch_all
              (block $outer_done
                (block $on_any
                  (try_table (catch_all $on_any)
                    (block $inner_done
                      (block $on_overflow (result i32 exnref)
                        (block $on_guard (result i32 i32)
                          (try_table (catch $guard_fault $on_guard) (catch_ref $overflow_fault $on_overflow)
                            (local.set $kres
                              (call_ref $kernel_fn
                                (struct.get $guard_node $vec_off (local.get $gn))
                                (struct.get $gnode $vec_off (local.get $dst))
                                (i32.const 12)
                                (local.get $w)
                                (struct.get $edge $kernel (local.get $edge))))
                            (local.set $kres (call $check_guard (local.get $gn) (local.get $kres)))
                            (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $kres))))
                            (br $inner_done)
                          )
                          (unreachable)
                        )
                        ;; Caught $guard_fault (node_id, energy)
                        (local.set $fault_en)
                        (local.set $fault_id)
                        (global.set $g_faults_guard (i32.add (global.get $g_faults_guard) (i32.const 1)))
                        (call $log_fault (i32.const 1) (local.get $fault_id) (local.get $fault_en))
                        (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.xor (local.get $fault_id) (local.get $fault_en)))))
                        (br $inner_done)
                      )
                      ;; Caught $overflow_fault via catch_ref -> log & re-throw via throw_ref!
                      (local.set $exn)
                      (local.set $ov_code)
                      (global.set $g_faults_overflow (i32.add (global.get $g_faults_overflow) (i32.const 1)))
                      (call $log_fault (i32.const 2) (local.get $ov_code) (struct.get $guard_node $id (local.get $gn)))
                      (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $ov_code))))
                      (throw_ref (local.get $exn))
                    )
                    (br $outer_done)
                  )
                )
                ;; Outer catch_all recovery path
                (local.set $acc (call $mix64 (local.get $acc) (i64.const 0xE7707C0DE)))
              )
            )
            (else
              ;; $router_node: dual-memory cross-copy + relaxed-SIMD kernel
              (local.set $rn (ref.cast (ref $router_node) (local.get $cur)))
              (memory.copy $mem_aux $mem_vec
                (struct.get $router_node $alt_off (local.get $rn))
                (struct.get $router_node $vec_off (local.get $rn))
                (struct.get $router_node $tile_bytes (local.get $rn)))
              (local.set $kres
                (call_ref $kernel_fn
                  (struct.get $router_node $vec_off (local.get $rn))
                  (struct.get $router_node $alt_off (local.get $rn))
                  (i32.const 16)
                  (local.get $w)
                  (struct.get $edge $kernel (local.get $edge))))
              (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $kres))))
            )
          )
        )
      )

      (local.set $cur (local.get $dst))
      (local.set $steps (i32.sub (local.get $steps) (i32.const 1)))
      (local.set $burst (i32.sub (local.get $burst) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $hot (i32.gt_s (local.get $burst) (i32.const 0)))
    )

    ;; Tail-call alternate walker via `return_call_ref` or self via `return_call`
    (@metadata.code.branch_hint "\01")
    (if (i32.and (local.get $rng) (i32.const 3))
      (then
        (return_call $walk_step (local.get $cur) (local.get $steps) (local.get $acc) (local.get $rng))
      )
    )
    (return_call_ref $walk_fn
      (local.get $cur)
      (local.get $steps)
      (local.get $acc)
      (local.get $rng)
      (ref.as_non_null (table.get $walkers (i32.const 1))))
  )

  ;; Secondary tail-call walker: performs an intensified multi-kernel relaxed-SIMD
  ;; sweep over the current node's outgoing edges and tail-returns to $walk_step
  (func $walk_boost (type $walk_fn)
    (param $node (ref $gnode)) (param $steps i32) (param $acc i64) (param $rng i32) (result i64)
    (local $i i32)
    (local $edges (ref $edge_arr))
    (local $edge (ref $edge))
    (local $dst (ref $gnode))
    (local $kres i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $steps) (i32.const 0))
      (then (return (local.get $acc)))
    )

    (local.set $edges (struct.get $gnode $edges (local.get $node)))
    (local.set $i (i32.const 0))
    (loop $sweep
      (local.set $edge (ref.as_non_null (array.get $edge_arr (local.get $edges) (local.get $i))))
      (local.set $dst (ref.as_non_null (struct.get $edge $dst (local.get $edge))))
      (local.set $kres
        (call_ref $kernel_fn
          (struct.get $gnode $vec_off (local.get $node))
          (struct.get $gnode $vec_off (local.get $dst))
          (i32.const 16)
          (i31.get_s (struct.get $edge $weight (local.get $edge)))
          (struct.get $edge $kernel (local.get $edge))))
      (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $kres))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $sweep (i32.lt_u (local.get $i) (i32.const 4)))
    )

    (local.set $rng (call $lcg (local.get $rng)))
    (local.set $edge (ref.as_non_null (array.get $edge_arr (local.get $edges) (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 3)))))
    (local.set $dst (ref.as_non_null (struct.get $edge $dst (local.get $edge))))

    (return_call_ref $walk_fn
      (local.get $dst)
      (i32.sub (local.get $steps) (i32.const 1))
      (local.get $acc)
      (local.get $rng)
      (ref.as_non_null (table.get $walkers (i32.const 0))))
  )

  ;; ==========================================================================
  ;; Dual-Memory & GC Graph Initialization (Deterministic, Idempotent)
  ;; ==========================================================================
  (func $init_memories
    (local $i i32)
    (local $rng i32)
    (local $b0 i32)
    (local $b1 i32)
    (local $fv f32)

    ;; Zero histogram and audit log region in $mem_aux
    (memory.fill $mem_aux (global.get $AUX_HIST_OFF) (i32.const 0) (i32.const 16384))

    ;; Fill 64 KiB of quantized [0..63] byte vectors in $mem_vec and $mem_aux
    (local.set $rng (i32.const 0x2468ACE1))
    (local.set $i (i32.const 0))
    (loop $vec_lp
      (local.set $rng (call $lcg (local.get $rng)))
      (local.set $b0 (i32.and (i32.shr_u (local.get $rng) (i32.const 24)) (i32.const 63)))
      (local.set $b1 (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 63)))
      (i32.store8 $mem_vec (local.get $i) (local.get $b0))
      (i32.store8 $mem_aux (local.get $i) (local.get $b1))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $vec_lp (i32.lt_u (local.get $i) (i32.const 65536)))
    )

    ;; Fill 16 KiB (4,096 floats) of exact small integer f32s in [-8.0, +7.0] at $F32_BASE
    (local.set $i (i32.const 0))
    (loop $f32_lp
      (local.set $rng (call $lcg (local.get $rng)))
      (local.set $fv (f32.convert_i32_s (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 20)) (i32.const 15)) (i32.const 8))))
      (f32.store $mem_vec (i32.add (global.get $F32_BASE) (i32.shl (local.get $i) (i32.const 2))) (local.get $fv))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $f32_lp (i32.lt_u (local.get $i) (i32.const 4096)))
    )
  )

  (func $build_graph (result (ref $node_arr))
    (local $nodes (ref $node_arr))
    (local $i i32)
    (local $j i32)
    (local $kind i32)
    (local $voff i32)
    (local $edges (ref $edge_arr))
    (local $node (ref $gnode))
    (local $rng i32)
    (local $dst_idx i32)
    (local $kidx i32)
    (local $w i32)

    (local.set $nodes (array.new $node_arr (ref.null $gnode) (global.get $NUM_NODES)))
    (local.set $rng (i32.const 0x98765432))

    ;; Pass 1: Allocate 256 typed GC nodes (compute, guard, router)
    (local.set $i (i32.const 0))
    (loop $alloc_lp
      (local.set $rng (call $lcg (local.get $rng)))
      (local.set $edges (array.new $edge_arr (ref.null $edge) (i32.const 4)))
      (local.set $voff (i32.mul (local.get $i) (global.get $VEC_STRIDE)))
      (local.set $kind (i32.rem_u (local.get $i) (i32.const 6)))

      (local.set $node
        (if (result (ref $gnode)) (i32.lt_u (local.get $kind) (i32.const 4))
          (then
            ;; 4/6 compute nodes
            (struct.new $compute_node
              (local.get $i)
              (local.get $voff)
              (i32.const 0)
              (i32.const 0)
              (local.get $edges)
              (i32.add (i32.mul (local.get $i) (i32.const 17)) (i32.const 3))
              (i32.add (i32.const 16) (i32.and (local.get $i) (i32.const 15))))
          )
          (else
            (if (result (ref $gnode)) (i32.eq (local.get $kind) (i32.const 4))
              (then
                ;; 1/6 guard nodes (triggers $guard_fault & $overflow_fault inside try_table)
                (struct.new $guard_node
                  (local.get $i)
                  (local.get $voff)
                  (i32.const 0)
                  (i32.const 0)
                  (local.get $edges)
                  (i32.add (i32.const 480) (i32.and (local.get $i) (i32.const 127)))
                  (i32.add (i32.const 1000) (local.get $i)))
              )
              (else
                ;; 1/6 router nodes (dual-memory tile cross-copy)
                (struct.new $router_node
                  (local.get $i)
                  (local.get $voff)
                  (i32.const 0)
                  (i32.const 0)
                  (local.get $edges)
                  (i32.mul (i32.and (i32.add (local.get $i) (i32.const 73)) (i32.const 255)) (global.get $VEC_STRIDE))
                  (global.get $VEC_STRIDE))
              )
            )
          )
        )
      )
      (array.set $node_arr (local.get $nodes) (local.get $i) (local.get $node))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $alloc_lp (i32.lt_u (local.get $i) (global.get $NUM_NODES)))
    )

    ;; Pass 2: Wire 4 outgoing GC edges per node (1,024 edges) with i31 weights & kernel refs
    (local.set $i (i32.const 0))
    (loop $wire_lp
      (local.set $node (ref.as_non_null (array.get $node_arr (local.get $nodes) (local.get $i))))
      (local.set $edges (struct.get $gnode $edges (local.get $node)))
      (local.set $j (i32.const 0))
      (loop $edge_lp
        (local.set $rng (call $lcg (local.get $rng)))
        (local.set $dst_idx (i32.and (i32.shr_u (local.get $rng) (i32.const 20)) (i32.const 255)))
        (local.set $kidx (i32.and (i32.add (local.get $i) (local.get $j)) (i32.const 3)))
        (local.set $w (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 255)) (i32.const 128)))
        (array.set $edge_arr (local.get $edges) (local.get $j)
          (struct.new $edge
            (array.get $node_arr (local.get $nodes) (local.get $dst_idx))
            (ref.i31 (local.get $w))
            (ref.as_non_null (table.get $kernels (local.get $kidx)))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $edge_lp (i32.lt_u (local.get $j) (i32.const 4)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $wire_lp (i32.lt_u (local.get $i) (global.get $NUM_NODES)))
    )

    (local.get $nodes)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $nodes (ref $node_arr))
    (local $acc i64)
    (local $r i32)
    (local $start (ref $gnode))
    (local $i i32)
    (local $n (ref $gnode))
    (local $hist i32)

    ;; Reset globals for strict idempotency
    (global.set $g_faults_guard (i32.const 0))
    (global.set $g_faults_overflow (i32.const 0))
    (global.set $g_log_cursor (i32.const 0))

    ;; Initialize dual memories & 256-node GC rec graph
    (call $init_memories)
    (local.set $nodes (call $build_graph))

    ;; Run 8 multi-thousand-step hot walks (total = 24,000 steps) across the GC graph
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $r (i32.const 0))
    (loop $runs
      (local.set $start (ref.as_non_null (array.get $node_arr (local.get $nodes) (i32.mul (local.get $r) (i32.const 31)))))
      (local.set $acc
        (call $walk_step
          (local.get $start)
          (i32.const 3000)
          (local.get $acc)
          (i32.xor (i32.const 0xA5A51234) (i32.mul (local.get $r) (i32.const 0x9E3779B9)))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $runs (i32.lt_u (local.get $r) (i32.const 8)))
    )

    ;; Fold per-node GC visits, GC energy, $mem_aux histogram & fault audit counters
    (local.set $i (i32.const 0))
    (loop $fold_lp
      (local.set $n (ref.as_non_null (array.get $node_arr (local.get $nodes) (local.get $i))))
      (local.set $hist (i32.load $mem_aux (i32.add (global.get $AUX_HIST_OFF) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (struct.get $gnode $visits (local.get $n)))))
      (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (struct.get $gnode $energy (local.get $n)))))
      (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $hist))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $fold_lp (i32.lt_u (local.get $i) (global.get $NUM_NODES)))
    )

    ;; Fold exception recovery counts
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $g_faults_guard))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $g_faults_overflow))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (global.get $g_log_cursor))))

    (local.get $acc)
  )
)

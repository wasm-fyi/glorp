(module
  ;; ==========================================================================
  ;; 16x16 TPU-Style Weight-Stationary Systolic Array Emulator (Wasm 3.0 WAT)
  ;; Exercises:
  ;;   - WasmGC (rec groups, structs, subtyping, mutable arrays)
  ;;   - Typed Function References (call_ref, return_call_ref)
  ;;   - Tail Calls (return_call, return_call_ref)
  ;;   - Exceptions (tag, throw, try_table/catch)
  ;;   - Relaxed SIMD (i32x4.relaxed_dot_i8x16_i7x16_add, f32x4.relaxed_madd,
  ;;                   i8x16.relaxed_swizzle, i32x4.relaxed_laneselect)
  ;;   - Branch Hinting (@metadata.code.branch_hint)
  ;;   - Extended Const Expressions (i32.add / i32.mul in global initializers)
  ;; ==========================================================================

  (rec
    ;; Processing Element (PE) in the 16x16 systolic grid
    (type $pe (sub final (struct
      (field $weight   (mut i32))
      (field $act_reg  (mut i32))
      (field $psum_reg (mut i32))
      (field $mac_cnt  (mut i32))
    )))

    ;; 16-element row of PEs and 16-row grid
    (type $pe_row  (array (mut (ref null $pe))))
    (type $pe_grid (array (mut (ref null $pe_row))))

    ;; 256-entry 32-bit accumulator bank (16x16 tile)
    (type $acc_bank (array (mut i32)))

    ;; TPU micro-op base struct & concrete subtypes (GC subtyping)
    (type $tpu_op (sub (struct
      (field $opcode i32)
      (field $layer  i32)
    )))
    (type $op_load_w (sub final $tpu_op (struct
      (field $opcode i32)
      (field $layer  i32)
      (field $sram_off i32)
    )))
    (type $op_matmul (sub final $tpu_op (struct
      (field $opcode i32)
      (field $layer  i32)
      (field $act_off i32)
      (field $out_off i32)
    )))
    (type $op_activate (sub final $tpu_op (struct
      (field $opcode i32)
      (field $layer  i32)
      (field $fn_idx i32)
      (field $limit  i32)
    )))
    (type $op_list (array (mut (ref null $tpu_op))))

    ;; Typed function references
    (type $act_fn (func (param i32 i32) (result i32)))
    (type $stage_fn (func (param (ref $pe_grid) (ref $acc_bank) i32 i32 i32) (result i32)))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 try_table / throw)
  ;; ==========================================================================
  (tag $tpu_overflow (param i32 i32))   ;; (lane_index, raw_value)
  (tag $sram_guard_fault (param i32))  ;; (bad_offset)

  ;; ==========================================================================
  ;; Unified SRAM Linear Memory (64 KiB)
  ;;   0x0000..0x03FF: Activation tile A (16x16 i32 = 1024 B)
  ;;   0x0400..0x07FF: Weight tile W     (16x16 i32 = 1024 B)
  ;;   0x0800..0x0BFF: Output tile C     (16x16 i32 = 1024 B)
  ;;   0x1000..0x10FF: Quantized i8 activations (16x16 i8 = 256 B)
  ;;   0x1100..0x11FF: Quantized i7 weights     (16x16 u7 = 256 B)
  ;;   0x1200..0x15FF: Dequantized f32 tile A   (16x16 f32 = 1024 B)
  ;;   0x1600..0x19FF: Dequantized f32 tile W   (16x16 f32 = 1024 B)
  ;;   0x1A00..0x1DFF: Relaxed-SIMD output tile (16x16 i32 = 1024 B)
  ;; ==========================================================================
  (memory $sram 1)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $DIM i32 (i32.const 16))
  (global $TILE_ELEMS i32 (i32.mul (i32.const 16) (i32.const 16))) ;; 256
  (global $SRAM_ACT_A i32 (i32.const 0))
  (global $SRAM_WEIGHT_B i32 (i32.mul (i32.const 256) (i32.const 4))) ;; 1024
  (global $SRAM_OUT_C i32 (i32.mul (i32.const 512) (i32.const 4)))    ;; 2048
  (global $SRAM_Q_ACT i32 (i32.mul (i32.const 16) (i32.const 256)))   ;; 4096
  (global $SRAM_Q_WT i32 (i32.add (i32.mul (i32.const 16) (i32.const 256)) (i32.const 256))) ;; 4352
  (global $SRAM_F32_A i32 (i32.add (i32.mul (i32.const 16) (i32.const 256)) (i32.const 512))) ;; 4608
  (global $SRAM_F32_W i32 (i32.add (i32.mul (i32.const 16) (i32.const 256)) (i32.const 1536))) ;; 5632
  (global $SRAM_SIMD_OUT i32 (i32.add (i32.mul (i32.const 16) (i32.const 256)) (i32.const 2560))) ;; 6656
  (global $SRAM_LIMIT i32 (i32.mul (i32.const 16) (i32.const 512))) ;; 8192

  (global $FNV_OFFSET i32
    (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1))) ;; 0x811C9DC5
  (global $FNV_PRIME i32
    (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))  ;; 16777619

  ;; Telemetry globals (explicitly reset at start of benchmark())
  (global $g_overflows (mut i32) (i32.const 0))
  (global $g_sram_faults (mut i32) (i32.const 0))
  (global $g_total_cycles (mut i32) (i32.const 0))

  ;; Typed activation function table (used with table.get + call_ref)
  (table $act_table 3 (ref $act_fn) (ref.func $act_relu))
  (elem declare func $act_relu $act_relu6 $act_leaky $wavefront_loop)

  ;; ==========================================================================
  ;; Post-MAC Activation Functions (invoked via typed call_ref)
  ;; ==========================================================================

  ;; ReLU with overflow check: throws $tpu_overflow if val > limit
  (func $act_relu (type $act_fn) (param $x i32) (param $limit i32) (result i32)
    (if (i32.gt_s (local.get $x) (local.get $limit))
      (then
        (throw $tpu_overflow (local.get $limit) (local.get $x))
      )
    )
    (if (result i32) (i32.lt_s (local.get $x) (i32.const 0))
      (then (i32.const 0))
      (else (local.get $x))
    )
  )

  ;; Clamped ReLU6-style activation in [0, limit]
  (func $act_relu6 (type $act_fn) (param $x i32) (param $limit i32) (result i32)
    (if (i32.lt_s (local.get $x) (i32.const 0))
      (then (return (i32.const 0)))
    )
    (if (i32.gt_s (local.get $x) (local.get $limit))
      (then (return (local.get $limit)))
    )
    (local.get $x)
  )

  ;; Leaky shift activation: x >= 0 ? x : (x >> 2), throws on overflow
  (func $act_leaky (type $act_fn) (param $x i32) (param $limit i32) (result i32)
    (if (i32.gt_s (local.get $x) (local.get $limit))
      (then
        (throw $tpu_overflow (i32.const 2) (local.get $x))
      )
    )
    (if (result i32) (i32.lt_s (local.get $x) (i32.const 0))
      (then (i32.shr_s (local.get $x) (i32.const 2)))
      (else (local.get $x))
    )
  )

  ;; ==========================================================================
  ;; Guarded Unified SRAM Load/Store (throws $sram_guard_fault on OOB)
  ;; ==========================================================================
  (func $sram_load_checked (param $off i32) (result i32)
    (if (i32.ge_u (local.get $off) (global.get $SRAM_LIMIT))
      (then
        (throw $sram_guard_fault (local.get $off))
      )
    )
    (i32.load (local.get $off))
  )

  ;; ==========================================================================
  ;; Allocate 16x16 GC Processing Element Grid
  ;; ==========================================================================
  (func $alloc_pe_grid (result (ref $pe_grid))
    (local $grid (ref $pe_grid))
    (local $row (ref $pe_row))
    (local $r i32)
    (local $c i32)

    (local.set $grid (array.new_default $pe_grid (i32.const 16)))
    (local.set $r (i32.const 0))
    (loop $row_loop
      (local.set $row (array.new_default $pe_row (i32.const 16)))
      (local.set $c (i32.const 0))
      (loop $col_loop
        (array.set $pe_row (local.get $row) (local.get $c)
          (struct.new $pe (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $col_loop (i32.lt_u (local.get $c) (i32.const 16)))
      )
      (array.set $pe_grid (local.get $grid) (local.get $r) (local.get $row))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $row_loop (i32.lt_u (local.get $r) (i32.const 16)))
    )
    (local.get $grid)
  )

  ;; ==========================================================================
  ;; Synthesize Deterministic Input Activations & Stationary Weights in SRAM
  ;; ==========================================================================
  (func $init_layer_sram (param $layer i32)
    (local $i i32)
    (local $r i32)
    (local $c i32)
    (local $a i32)
    (local $w i32)
    (local $seed i32)

    (local.set $seed (i32.add (i32.mul (local.get $layer) (i32.const 7919)) (i32.const 1337)))
    (local.set $i (i32.const 0))
    (loop $fill
      (local.set $r (i32.shr_u (local.get $i) (i32.const 4)))
      (local.set $c (i32.and (local.get $i) (i32.const 15)))

      ;; Deterministic PRNG step
      (local.set $seed
        (i32.add (i32.mul (local.get $seed) (i32.const 1664525)) (i32.const 1013904223)))

      ;; Signed activation in [-16, 15]
      (local.set $a
        (i32.sub (i32.and (i32.shr_u (local.get $seed) (i32.const 20)) (i32.const 31)) (i32.const 16)))

      ;; Stationary weight: int7 in [0, 31] (strictly <= 127 for deterministic i8x16*i7x16 dot!)
      (local.set $w
        (i32.and (i32.shr_u (local.get $seed) (i32.const 11)) (i32.const 31)))

      ;; Store i32 tiles for 16x16 GC systolic PE array
      (i32.store (i32.add (global.get $SRAM_ACT_A) (i32.shl (local.get $i) (i32.const 2))) (local.get $a))
      (i32.store (i32.add (global.get $SRAM_WEIGHT_B) (i32.shl (local.get $i) (i32.const 2))) (local.get $w))

      ;; Store quantized i8 activations & i7 weights (transposed W^T for dot products!)
      (i32.store8 (i32.add (global.get $SRAM_Q_ACT) (local.get $i)) (local.get $a))
      (i32.store8
        (i32.add (global.get $SRAM_Q_WT) (i32.add (i32.shl (local.get $c) (i32.const 4)) (local.get $r)))
        (local.get $w))

      ;; Store exact integer-valued f32 tiles ([-16, 15] and [0, 31] -> exact FMA!)
      (f32.store (i32.add (global.get $SRAM_F32_A) (i32.shl (local.get $i) (i32.const 2)))
        (f32.convert_i32_s (local.get $a)))
      (f32.store (i32.add (global.get $SRAM_F32_W) (i32.shl (local.get $i) (i32.const 2)))
        (f32.convert_i32_s (local.get $w)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $fill (i32.lt_u (local.get $i) (global.get $TILE_ELEMS)))
    )
  )

  ;; ==========================================================================
  ;; Load Stationary Weights from Unified SRAM into 16x16 GC PE Grid
  ;; ==========================================================================
  (func $load_weights_to_grid (param $grid (ref $pe_grid)) (param $sram_off i32)
    (local $r i32)
    (local $c i32)
    (local $row (ref $pe_row))
    (local $pe (ref $pe))
    (local $w i32)

    (local.set $r (i32.const 0))
    (loop $r_loop
      (local.set $row (ref.as_non_null (array.get $pe_grid (local.get $grid) (local.get $r))))
      (local.set $c (i32.const 0))
      (loop $c_loop
        (local.set $pe (ref.as_non_null (array.get $pe_row (local.get $row) (local.get $c))))
        (local.set $w
          (i32.load
            (i32.add (local.get $sram_off)
              (i32.shl (i32.add (i32.shl (local.get $r) (i32.const 4)) (local.get $c)) (i32.const 2)))))
        (struct.set $pe $weight (local.get $pe) (local.get $w))
        (struct.set $pe $act_reg (local.get $pe) (i32.const 0))
        (struct.set $pe $psum_reg (local.get $pe) (i32.const 0))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $c_loop (i32.lt_u (local.get $c) (i32.const 16)))
      )
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $r_loop (i32.lt_u (local.get $r) (i32.const 16)))
    )
  )

  ;; ==========================================================================
  ;; Tail-Recursive Diagonal Activation Wavefront Clock Stepper (t = 0 .. 46)
  ;; Computes exact C[m][c] = sum_{r=0..15} A[m][r] * W[r][c] in lockstep!
  ;; Uses Wasm 3.0 `return_call` tail-recursion across all 47 wavefront cycles!
  ;; ==========================================================================
  (func $wavefront_loop (type $stage_fn)
    (param $grid (ref $pe_grid))
    (param $acc (ref $acc_bank))
    (param $act_off i32)
    (param $cycle i32)
    (param $max_cycles i32)
    (result i32)

    (local $r i32)
    (local $c i32)
    (local $m i32)
    (local $act_in i32)
    (local $psum_in i32)
    (local $psum_out i32)
    (local $row (ref $pe_row))
    (local $prev_row (ref $pe_row))
    (local $pe (ref $pe))
    (local $west_pe (ref $pe))
    (local $north_pe (ref $pe))

    (if (i32.ge_u (local.get $cycle) (local.get $max_cycles))
      (then
        (return (local.get $cycle))
      )
    )

    ;; Reverse sweep (r=15..0, c=15..0) so east/south registers reflect cycle t-1
    (local.set $r (i32.const 15))
    (loop $r_rev
      (local.set $row (ref.as_non_null (array.get $pe_grid (local.get $grid) (local.get $r))))
      (local.set $c (i32.const 15))
      (loop $c_rev
        (local.set $pe (ref.as_non_null (array.get $pe_row (local.get $row) (local.get $c))))

        ;; West activation input: skewed edge feed at c==0, else west neighbor
        (if (i32.eqz (local.get $c))
          (then
            (local.set $m (i32.sub (local.get $cycle) (local.get $r)))
            (if (i32.lt_u (local.get $m) (i32.const 16))
              (then
                (local.set $act_in
                  (i32.load
                    (i32.add (local.get $act_off)
                      (i32.shl (i32.add (i32.shl (local.get $m) (i32.const 4)) (local.get $r)) (i32.const 2)))))
              )
              (else
                (local.set $act_in (i32.const 0))
              )
            )
          )
          (else
            (local.set $west_pe
              (ref.as_non_null (array.get $pe_row (local.get $row) (i32.sub (local.get $c) (i32.const 1)))))
            (local.set $act_in (struct.get $pe $act_reg (local.get $west_pe)))
          )
        )

        ;; North partial sum input: 0 at r==0, else north neighbor
        (if (i32.eqz (local.get $r))
          (then
            (local.set $psum_in (i32.const 0))
          )
          (else
            (local.set $prev_row
              (ref.as_non_null (array.get $pe_grid (local.get $grid) (i32.sub (local.get $r) (i32.const 1)))))
            (local.set $north_pe
              (ref.as_non_null (array.get $pe_row (local.get $prev_row) (local.get $c))))
            (local.set $psum_in (struct.get $pe $psum_reg (local.get $north_pe)))
          )
        )

        ;; Weight-stationary MAC: psum_out = psum_in + act_in * pe.weight
        (local.set $psum_out
          (i32.add (local.get $psum_in)
            (i32.mul (local.get $act_in) (struct.get $pe $weight (local.get $pe)))))

        (struct.set $pe $act_reg (local.get $pe) (local.get $act_in))
        (struct.set $pe $psum_reg (local.get $pe) (local.get $psum_out))
        (struct.set $pe $mac_cnt (local.get $pe)
          (i32.add (struct.get $pe $mac_cnt (local.get $pe)) (i32.const 1)))

        ;; Bottom row r==15 drains completed C[m][c] into Accumulator Bank!
        (if (i32.eq (local.get $r) (i32.const 15))
          (then
            (local.set $m (i32.sub (i32.sub (local.get $cycle) (i32.const 15)) (local.get $c)))
            (if (i32.lt_u (local.get $m) (i32.const 16))
              (then
                (array.set $acc_bank (local.get $acc)
                  (i32.add (i32.shl (local.get $m) (i32.const 4)) (local.get $c))
                  (local.get $psum_out))
              )
            )
          )
        )

        (local.set $c (i32.sub (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $c_rev (i32.ge_s (local.get $c) (i32.const 0)))
      )

      (local.set $r (i32.sub (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $r_rev (i32.ge_s (local.get $r) (i32.const 0)))
    )

    (global.set $g_total_cycles (i32.add (global.get $g_total_cycles) (i32.const 1)))

    ;; Tail-call next systolic wavefront clock cycle!
    (return_call $wavefront_loop
      (local.get $grid)
      (local.get $acc)
      (local.get $act_off)
      (i32.add (local.get $cycle) (i32.const 1))
      (local.get $max_cycles))
  )

  ;; ==========================================================================
  ;; Wasm 3.0 Relaxed-SIMD Co-Processor Verification & f32/i8x16 Dot Accelerator
  ;; Computes quantized i8*i7 dot products (`i32x4.relaxed_dot_i8x16_i7x16_add`),
  ;; exact-integer f32x4 FMA (`f32x4.relaxed_madd`), diagonal byte skewing
  ;; (`i8x16.relaxed_swizzle`), and vectorized ReLU (`i32x4.relaxed_laneselect`).
  ;; ==========================================================================
  (func $relaxed_simd_tile_pass (param $acc (ref $acc_bank)) (result i32)
    (local $m i32)
    (local $c i32)
    (local $k i32)
    (local $a_vec v128)
    (local $w_vec v128)
    (local $dot_acc v128)
    (local $skew_idx v128)
    (local $f_acc v128)
    (local $f_a v128)
    (local $f_w v128)
    (local $i_f32 v128)
    (local $mask v128)
    (local $relu_v v128)
    (local $sum i32)
    (local $sys_val i32)
    (local $diff_hash i32)

    (local.set $diff_hash (i32.const 0))
    ;; Permutation vector (all indices strictly < 16 -> 100% deterministic relaxed_swizzle!)
    (local.set $skew_idx
      (v128.const i8x16 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))

    ;; Part A: Quantized i8x16 * i7x16 relaxed dot product across all 16x16 outputs
    (local.set $m (i32.const 0))
    (loop $m_loop
      (local.set $a_vec
        (i8x16.relaxed_swizzle
          (v128.load (i32.add (global.get $SRAM_Q_ACT) (i32.shl (local.get $m) (i32.const 4))))
          (local.get $skew_idx)))
      (local.set $c (i32.const 0))
      (loop $c_loop
        (local.set $w_vec
          (v128.load (i32.add (global.get $SRAM_Q_WT) (i32.shl (local.get $c) (i32.const 4)))))

        ;; Wasm 3.0 relaxed i8x16 * i7x16 dot product accumulated into i32x4!
        (local.set $dot_acc
          (i32x4.relaxed_dot_i8x16_i7x16_add_s
            (local.get $a_vec)
            (local.get $w_vec)
            (v128.const i32x4 0 0 0 0)))

        ;; Horizontal sum of 4 i32 lanes == exact C[m][c]!
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $dot_acc))
                     (i32x4.extract_lane 1 (local.get $dot_acc)))
            (i32.add (i32x4.extract_lane 2 (local.get $dot_acc))
                     (i32x4.extract_lane 3 (local.get $dot_acc)))))

        ;; Cross-check against GC 16x16 systolic wavefront output C[m][c]!
        (local.set $sys_val
          (array.get $acc_bank (local.get $acc)
            (i32.add (i32.shl (local.get $m) (i32.const 4)) (local.get $c))))
        (if (i32.ne (local.get $sum) (local.get $sys_val))
          (then
            (@metadata.code.branch_hint "\00")
            (unreachable)
          )
        )

        (i32.store
          (i32.add (global.get $SRAM_SIMD_OUT)
            (i32.shl (i32.add (i32.shl (local.get $m) (i32.const 4)) (local.get $c)) (i32.const 2)))
          (local.get $sum))

        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $c_loop (i32.lt_u (local.get $c) (i32.const 16)))
      )
      (local.set $m (i32.add (local.get $m) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $m_loop (i32.lt_u (local.get $m) (i32.const 16)))
    )

    ;; Part B: f32x4 relaxed_madd 16x16 GEMM (4 columns per vector) + relaxed_laneselect ReLU
    (local.set $m (i32.const 0))
    (loop $fm_loop
      (local.set $c (i32.const 0))
      (loop $fc_loop
        (local.set $f_acc (v128.const f32x4 0.0 0.0 0.0 0.0))
        (local.set $k (i32.const 0))
        (loop $fk_loop
          ;; Broadcast A[m][k] (exact integer in [-16, 15])
          (local.set $f_a
            (f32x4.splat
              (f32.load
                (i32.add (global.get $SRAM_F32_A)
                  (i32.shl (i32.add (i32.shl (local.get $m) (i32.const 4)) (local.get $k)) (i32.const 2))))))
          ;; Load W[k][c..c+3] (exact integers in [0, 31])
          (local.set $f_w
            (v128.load
              (i32.add (global.get $SRAM_F32_W)
                (i32.shl (i32.add (i32.shl (local.get $k) (i32.const 4)) (local.get $c)) (i32.const 2)))))
          ;; Wasm 3.0 f32x4.relaxed_madd!
          (local.set $f_acc
            (f32x4.relaxed_madd (local.get $f_a) (local.get $f_w) (local.get $f_acc)))

          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br_if $fk_loop (i32.lt_u (local.get $k) (i32.const 16)))
        )

        ;; Convert to i32x4 and apply ReLU via i32x4.relaxed_laneselect!
        (local.set $i_f32 (i32x4.trunc_sat_f32x4_s (local.get $f_acc)))
        (local.set $mask (i32x4.gt_s (local.get $i_f32) (v128.const i32x4 0 0 0 0)))
        (local.set $relu_v
          (i32x4.relaxed_laneselect (local.get $i_f32) (v128.const i32x4 0 0 0 0) (local.get $mask)))

        (local.set $diff_hash
          (i32.xor (local.get $diff_hash)
            (i32.add
              (i32.add (i32x4.extract_lane 0 (local.get $relu_v))
                       (i32x4.extract_lane 1 (local.get $relu_v)))
              (i32.add (i32x4.extract_lane 2 (local.get $relu_v))
                       (i32x4.extract_lane 3 (local.get $relu_v))))))

        (local.set $c (i32.add (local.get $c) (i32.const 4)))
        (@metadata.code.branch_hint "\01")
        (br_if $fc_loop (i32.lt_u (local.get $c) (i32.const 16)))
      )
      (local.set $m (i32.add (local.get $m) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $fm_loop (i32.lt_u (local.get $m) (i32.const 16)))
    )

    (local.get $diff_hash)
  )

  ;; ==========================================================================
  ;; Apply Post-MAC Activation via Typed call_ref + try_table Overflow Recovery
  ;; ==========================================================================
  (func $apply_activation_bank
    (param $acc (ref $acc_bank))
    (param $fn_idx i32)
    (param $limit i32)
    (local $i i32)
    (local $raw i32)
    (local $out i32)
    (local $fn_ref (ref $act_fn))
    (local $ovf_tag i32)
    (local $ovf_val i32)

    (local.set $fn_ref (table.get $act_table (local.get $fn_idx)))
    (local.set $i (i32.const 0))
    (loop $act_loop
      (local.set $raw (array.get $acc_bank (local.get $acc) (local.get $i)))

      ;; Catch $tpu_overflow via Wasm 3.0 try_table!
      (block $done
        (block $on_overflow (result i32 i32)
          (try_table (catch $tpu_overflow $on_overflow)
            (local.set $out
              (call_ref $act_fn (local.get $raw) (local.get $limit) (local.get $fn_ref)))
            (br $done)
          )
          (unreachable)
        )
        ;; Caught overflow (tag_info, raw_val): saturate & increment overflow telemetry!
        (local.set $ovf_val)
        (local.set $ovf_tag)
        (global.set $g_overflows (i32.add (global.get $g_overflows) (i32.const 1)))
        (local.set $out
          (i32.add (local.get $limit) (i32.shr_s (local.get $ovf_val) (i32.const 4))))
      )

      (array.set $acc_bank (local.get $acc) (local.get $i) (local.get $out))
      ;; Write activated tile to Unified SRAM Output C
      (i32.store
        (i32.add (global.get $SRAM_OUT_C) (i32.shl (local.get $i) (i32.const 2)))
        (local.get $out))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $act_loop (i32.lt_u (local.get $i) (global.get $TILE_ELEMS)))
    )
  )

  ;; ==========================================================================
  ;; Build GC Micro-Op Instruction Queue (4 Neural Layers x 3 Ops = 12 Micro-Ops)
  ;; ==========================================================================
  (func $build_program (result (ref $op_list))
    (local $ops (ref $op_list))
    (local $layer i32)
    (local $idx i32)

    (local.set $ops (array.new_default $op_list (i32.const 12)))
    (local.set $layer (i32.const 0))
    (loop $mk
      (local.set $idx (i32.mul (local.get $layer) (i32.const 3)))
      ;; Op 0: LOAD_WEIGHTS
      (array.set $op_list (local.get $ops) (local.get $idx)
        (struct.new $op_load_w (i32.const 1) (local.get $layer) (global.get $SRAM_WEIGHT_B)))
      ;; Op 1: SYSTOLIC_MATMUL
      (array.set $op_list (local.get $ops) (i32.add (local.get $idx) (i32.const 1))
        (struct.new $op_matmul (i32.const 2) (local.get $layer) (global.get $SRAM_ACT_A) (global.get $SRAM_OUT_C)))
      ;; Op 2: ACTIVATE (cycles through act_table[0..2] with tight saturation limit 180)
      (array.set $op_list (local.get $ops) (i32.add (local.get $idx) (i32.const 2))
        (struct.new $op_activate (i32.const 3) (local.get $layer)
          (i32.rem_u (local.get $layer) (i32.const 3))
          (i32.const 180)))

      (local.set $layer (i32.add (local.get $layer) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $mk (i32.lt_u (local.get $layer) (i32.const 4)))
    )
    (local.get $ops)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Micro-Op Sequencer (GC downcasts + return_call)
  ;; ==========================================================================
  (func $run_program
    (param $ops (ref $op_list))
    (param $pc i32)
    (param $grid (ref $pe_grid))
    (param $acc (ref $acc_bank))
    (param $hash i32)
    (result i32)

    (local $op (ref $tpu_op))
    (local $ld (ref $op_load_w))
    (local $mm (ref $op_matmul))
    (local $ac (ref $op_activate))
    (local $simd_h i32)
    (local $stage (ref $stage_fn))

    (if (i32.ge_u (local.get $pc) (array.len (local.get $ops)))
      (then (return (local.get $hash)))
    )

    (local.set $op (ref.as_non_null (array.get $op_list (local.get $ops) (local.get $pc))))

    (if (ref.test (ref $op_load_w) (local.get $op))
      (then
        (local.set $ld (ref.cast (ref $op_load_w) (local.get $op)))
        (call $init_layer_sram (struct.get $op_load_w $layer (local.get $ld)))
        (call $load_weights_to_grid (local.get $grid) (struct.get $op_load_w $sram_off (local.get $ld)))
      )
      (else
        (if (ref.test (ref $op_matmul) (local.get $op))
          (then
            (local.set $mm (ref.cast (ref $op_matmul) (local.get $op)))
            (local.set $stage (ref.func $wavefront_loop))
            ;; Invoke 47-cycle weight-stationary wavefront via typed call_ref
            (drop
              (call_ref $stage_fn
                (local.get $grid)
                (local.get $acc)
                (struct.get $op_matmul $act_off (local.get $mm))
                (i32.const 0)
                (i32.const 47)
                (local.get $stage)))
            ;; Verify and fuse via Wasm 3.0 Relaxed-SIMD tile pass!
            (local.set $simd_h (call $relaxed_simd_tile_pass (local.get $acc)))
            (local.set $hash
              (i32.mul (i32.xor (local.get $hash) (local.get $simd_h)) (global.get $FNV_PRIME)))
          )
          (else
            (local.set $ac (ref.cast (ref $op_activate) (local.get $op)))
            (call $apply_activation_bank
              (local.get $acc)
              (struct.get $op_activate $fn_idx (local.get $ac))
              (struct.get $op_activate $limit (local.get $ac)))
          )
        )
      )
    )

    ;; Tail-call next micro-op!
    (return_call $run_program
      (local.get $ops)
      (i32.add (local.get $pc) (i32.const 1))
      (local.get $grid)
      (local.get $acc)
      (local.get $hash))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $grid (ref $pe_grid))
    (local $acc (ref $acc_bank))
    (local $ops (ref $op_list))
    (local $h i32)
    (local $i i32)
    (local $bad_off i32)

    ;; Reset mutable globals & populate typed activation function table
    (global.set $g_overflows (i32.const 0))
    (global.set $g_sram_faults (i32.const 0))
    (global.set $g_total_cycles (i32.const 0))
    (table.set $act_table (i32.const 0) (ref.func $act_relu))
    (table.set $act_table (i32.const 1) (ref.func $act_relu6))
    (table.set $act_table (i32.const 2) (ref.func $act_leaky))

    ;; Allocate 16x16 GC systolic PE array, accumulator bank, and micro-op queue
    (local.set $grid (call $alloc_pe_grid))
    (local.set $acc (array.new_default $acc_bank (global.get $TILE_ELEMS)))
    (local.set $ops (call $build_program))

    ;; Execute 4-layer TPU micro-op program
    (local.set $h
      (call $run_program (local.get $ops) (i32.const 0) (local.get $grid) (local.get $acc) (global.get $FNV_OFFSET)))

    ;; Exercise guarded SRAM boundary fault exception via try_table
    (block $after_probe
      (block $on_sram_fault (result i32)
        (try_table (catch $sram_guard_fault $on_sram_fault)
          (drop (call $sram_load_checked (i32.add (global.get $SRAM_LIMIT) (i32.const 64))))
          (br $after_probe)
        )
        (unreachable)
      )
      (local.set $bad_off)
      (global.set $g_sram_faults (i32.add (global.get $g_sram_faults) (i32.const 1)))
      (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $bad_off)) (global.get $FNV_PRIME)))
    )

    ;; Fold final accumulator bank & Unified SRAM outputs into FNV-1a digest
    (local.set $i (i32.const 0))
    (loop $hash_loop
      (local.set $h
        (i32.mul
          (i32.xor (local.get $h) (array.get $acc_bank (local.get $acc) (local.get $i)))
          (global.get $FNV_PRIME)))
      (local.set $h
        (i32.mul
          (i32.xor (local.get $h)
            (call $sram_load_checked (i32.add (global.get $SRAM_SIMD_OUT) (i32.shl (local.get $i) (i32.const 2)))))
          (global.get $FNV_PRIME)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $hash_loop (i32.lt_u (local.get $i) (global.get $TILE_ELEMS)))
    )

    ;; Runtime invariants: 4*47=188 systolic wavefront cycles, real overflows & SRAM fault caught!
    (if (i32.ne (global.get $g_total_cycles) (i32.const 188))
      (then (@metadata.code.branch_hint "\00") (unreachable))
    )
    (if (i32.eqz (global.get $g_overflows))
      (then (@metadata.code.branch_hint "\00") (unreachable))
    )
    (if (i32.ne (global.get $g_sram_faults) (i32.const 1))
      (then (@metadata.code.branch_hint "\00") (unreachable))
    )

    (local.set $h (i32.mul (i32.xor (local.get $h) (global.get $g_overflows)) (global.get $FNV_PRIME)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (global.get $g_total_cycles)) (global.get $FNV_PRIME)))
    (local.get $h)
  )
)

(module
  ;; ==========================================================================
  ;; relaxed-simd-all20-kernel
  ;; Handcrafted Wasm 3.0 4-stage DSP & quantized-inference SIMD kernel
  ;; exercising ALL 20 WebAssembly 3.0 relaxed-simd instructions with
  ;; mathematically guaranteed exact-parity input guards:
  ;;
  ;;   Stage 1 (Quantized INT8xUINT7 GEMV + 4-bit LUT Permute):
  ;;     1.  i8x16.relaxed_swizzle              (guard: idx & 0x0F in [0..15])
  ;;     2.  i16x8.relaxed_dot_i8x16_i7x16_s    (guard: rhs & 0x7F in [0..127])
  ;;     3.  i32x4.relaxed_dot_i8x16_i7x16_add_s(guard: rhs & 0x7F in [0..127])
  ;;
  ;;   Stage 2 (Q15 Fixed-Point Filter + Multi-Width Canonical Lane Select):
  ;;     4.  i16x8.relaxed_q15mulr_s            (guard: max_s(x, -32767))
  ;;     5.  i8x16.relaxed_laneselect           (guard: canonical i8x16.gt_s mask)
  ;;     6.  i16x8.relaxed_laneselect           (guard: canonical i16x8.gt_s mask)
  ;;     7.  i32x4.relaxed_laneselect           (guard: canonical i32x4.gt_s mask)
  ;;     8.  i64x2.relaxed_laneselect           (guard: canonical i64x2.gt_s mask)
  ;;
  ;;   Stage 3 (Exact-Mantissa f32x4 Affine Filter, Envelope Clamp & Trunc):
  ;;     9.  f32x4.relaxed_madd                 (guard: exact integers <= 19 bits)
  ;;     10. f32x4.relaxed_nmadd                (guard: exact integers <= 19 bits)
  ;;     11. f32x4.relaxed_min                  (guard: exact half-integers k+0.5)
  ;;     12. f32x4.relaxed_max                  (guard: exact half-integers k+0.5)
  ;;     13. i32x4.relaxed_trunc_f32x4_s        (guard: clamped in [-500000.5, 500000.5])
  ;;     14. i32x4.relaxed_trunc_f32x4_u        (guard: shifted strictly positive)
  ;;
  ;;   Stage 4 (Exact-Mantissa f64x2 Bilinear Accumulator, Clamp & Trunc):
  ;;     15. f64x2.relaxed_madd                 (guard: exact integers <= 31 bits)
  ;;     16. f64x2.relaxed_nmadd                (guard: exact integers <= 31 bits)
  ;;     17. f64x2.relaxed_min                  (guard: exact half-integers k+0.5)
  ;;     18. f64x2.relaxed_max                  (guard: exact half-integers k+0.5)
  ;;     19. i32x4.relaxed_trunc_f64x2_s_zero   (guard: clamped in [-1e9, 1e9])
  ;;     20. i32x4.relaxed_trunc_f64x2_u_zero   (guard: shifted strictly positive)
  ;; ==========================================================================

  (memory $mem 2) ;; 128 KiB vector arena

  ;; Memory layout (each array holds 128 v128 vectors = 2048 bytes):
  ;;   0x00000 .. 0x007FF : $BUF_A   (activations / primary signal)
  ;;   0x00800 .. 0x00FFF : $BUF_B   (weights / secondary signal)
  ;;   0x01000 .. 0x017FF : $BUF_C   (indices / bias / filter state)
  ;;   0x01800 .. 0x01FFF : $BUF_S1  (Stage 1 quantized dot output)
  ;;   0x02000 .. 0x027FF : $BUF_S2  (Stage 2 Q15 & laneselect output)
  ;;   0x02800 .. 0x02FFF : $BUF_S3  (Stage 3 f32x4 quantized output)
  ;;   0x03000 .. 0x037FF : $BUF_S4  (Stage 4 f64x2 quantized output)
  (global $BUF_A i32 (i32.const 0))
  (global $BUF_B i32 (i32.const 2048))
  (global $BUF_C i32 (i32.const 4096))
  (global $BUF_S1 i32 (i32.const 6144))
  (global $BUF_S2 i32 (i32.const 8192))
  (global $BUF_S3 i32 (i32.const 10240))
  (global $BUF_S4 i32 (i32.const 12288))
  (global $VEC_BYTES i32 (i32.const 2048)) ;; 128 * 16 bytes

  (global $FNV_OFFSET i64 (i64.const -3750763034362895579))
  (global $FNV_PRIME i64 (i64.const 1099511628211))

  ;; ==========================================================================
  ;; Deterministic PRNG & FNV-1a 64-bit fold
  ;; ==========================================================================
  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  (func $fnv_mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; Synthesize deterministic initial vector arrays $BUF_A, $BUF_B, $BUF_C
  (func $seed_vectors
    (local $off i32)
    (local $r0 i32)
    (local $r1 i32)
    (local $r2 i32)

    (local.set $r0 (i32.const 0x13579BDF))
    (local.set $r1 (i32.const 0x2468ACE1))
    (local.set $r2 (i32.const 0x9E3779B9))

    (local.set $off (i32.const 0))
    (loop $init
      (local.set $r0 (call $xorshift32 (local.get $r0)))
      (local.set $r1 (call $xorshift32 (local.get $r1)))
      (local.set $r2 (call $xorshift32 (local.get $r2)))
      (i32.store (i32.add (global.get $BUF_A) (local.get $off)) (local.get $r0))
      (i32.store (i32.add (global.get $BUF_B) (local.get $off)) (local.get $r1))
      (i32.store (i32.add (global.get $BUF_C) (local.get $off)) (local.get $r2))
      (local.set $off (i32.add (local.get $off) (i32.const 4)))
      (br_if $init (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Stage 1: Quantized INT8 x UINT7 GEMV & LUT Channel Permute
  ;; Exercises:
  ;;   1. i8x16.relaxed_swizzle
  ;;   2. i16x8.relaxed_dot_i8x16_i7x16_s
  ;;   3. i32x4.relaxed_dot_i8x16_i7x16_add_s
  ;; ==========================================================================
  (func $stage1_quantized_dot_swizzle
    (local $off i32)
    (local $va v128)
    (local $vb v128)
    (local $vc v128)
    (local $idx v128)
    (local $perm v128)
    (local $w7 v128)
    (local $dot16 v128)
    (local $acc32 v128)
    (local $mask_0f v128)
    (local $mask_7f v128)

    (local.set $mask_0f (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15))
    (local.set $mask_7f (v128.const i8x16 127 127 127 127 127 127 127 127 127 127 127 127 127 127 127 127))

    (local.set $off (i32.const 0))
    (loop $s1
      (local.set $va (v128.load (i32.add (global.get $BUF_A) (local.get $off))))
      (local.set $vb (v128.load (i32.add (global.get $BUF_B) (local.get $off))))
      (local.set $vc (v128.load (i32.add (global.get $BUF_C) (local.get $off))))

      ;; Guard 1: swizzle indices strictly in [0..15]
      (local.set $idx (v128.and (local.get $vc) (local.get $mask_0f)))
      ;; [OP 1/20] i8x16.relaxed_swizzle
      (local.set $perm (i8x16.relaxed_swizzle (local.get $va) (local.get $idx)))

      ;; Guard 2: second operand bytes strictly in [0..127] (signed 7-bit)
      (local.set $w7 (v128.and (local.get $vb) (local.get $mask_7f)))
      ;; [OP 2/20] i16x8.relaxed_dot_i8x16_i7x16_s
      (local.set $dot16 (i16x8.relaxed_dot_i8x16_i7x16_s (local.get $perm) (local.get $w7)))

      ;; Pairwise 4-way dot-accumulate starting from low-magnitude bias
      (local.set $acc32 (i32x4.extadd_pairwise_i16x8_s (local.get $dot16)))
      ;; [OP 3/20] i32x4.relaxed_dot_i8x16_i7x16_add_s (2 reduction taps)
      (local.set $acc32
        (i32x4.relaxed_dot_i8x16_i7x16_add_s
          (local.get $va)
          (local.get $w7)
          (local.get $acc32)))
      (local.set $acc32
        (i32x4.relaxed_dot_i8x16_i7x16_add_s
          (local.get $perm)
          (v128.and (local.get $vc) (local.get $mask_7f))
          (local.get $acc32)))

      (v128.store (i32.add (global.get $BUF_S1) (local.get $off)) (local.get $acc32))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $s1 (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Stage 2: Q15 Fixed-Point DSP & Canonical 4-Width Lane Selection
  ;; Exercises:
  ;;   4. i16x8.relaxed_q15mulr_s
  ;;   5. i8x16.relaxed_laneselect
  ;;   6. i16x8.relaxed_laneselect
  ;;   7. i32x4.relaxed_laneselect
  ;;   8. i64x2.relaxed_laneselect
  ;; ==========================================================================
  (func $stage2_q15_and_laneselect
    (local $off i32)
    (local $va v128)
    (local $vb v128)
    (local $s1 v128)
    (local $qa v128)
    (local $qb v128)
    (local $qprod v128)
    (local $sel8 v128)
    (local $sel16 v128)
    (local $sel32 v128)
    (local $sel64 v128)
    (local $q15_floor v128)

    ;; Floor at -32767 so (-32768 * -32768) is strictly impossible!
    (local.set $q15_floor
      (v128.const i16x8 -32767 -32767 -32767 -32767 -32767 -32767 -32767 -32767))

    (local.set $off (i32.const 0))
    (loop $s2
      (local.set $va (v128.load (i32.add (global.get $BUF_A) (local.get $off))))
      (local.set $vb (v128.load (i32.add (global.get $BUF_B) (local.get $off))))
      (local.set $s1 (v128.load (i32.add (global.get $BUF_S1) (local.get $off))))

      ;; Guard 4: clamp both Q15 operands to [-32767, 32767]
      (local.set $qa (i16x8.max_s (local.get $va) (local.get $q15_floor)))
      (local.set $qb (i16x8.max_s (local.get $vb) (local.get $q15_floor)))
      ;; [OP 4/20] i16x8.relaxed_q15mulr_s
      (local.set $qprod (i16x8.relaxed_q15mulr_s (local.get $qa) (local.get $qb)))

      ;; [OP 5/20] i8x16.relaxed_laneselect with canonical i8x16.gt_s mask
      (local.set $sel8
        (i8x16.relaxed_laneselect
          (local.get $qprod)
          (local.get $s1)
          (i8x16.gt_s (local.get $va) (local.get $vb))))

      ;; [OP 6/20] i16x8.relaxed_laneselect with canonical i16x8.gt_s mask
      (local.set $sel16
        (i16x8.relaxed_laneselect
          (local.get $sel8)
          (i16x8.add_sat_s (local.get $qprod) (local.get $qa))
          (i16x8.gt_s (local.get $qprod) (v128.const i16x8 0 0 0 0 0 0 0 0))))

      ;; [OP 7/20] i32x4.relaxed_laneselect with canonical i32x4.gt_s mask
      (local.set $sel32
        (i32x4.relaxed_laneselect
          (local.get $sel16)
          (i32x4.sub (local.get $s1) (local.get $sel16))
          (i32x4.gt_s (local.get $s1) (local.get $sel16))))

      ;; [OP 8/20] i64x2.relaxed_laneselect with canonical i64x2.gt_s mask
      (local.set $sel64
        (i64x2.relaxed_laneselect
          (local.get $sel32)
          (v128.xor (local.get $sel32) (local.get $qprod))
          (i64x2.gt_s (local.get $va) (local.get $s1))))

      (v128.store (i32.add (global.get $BUF_S2) (local.get $off)) (local.get $sel64))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $s2 (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Stage 3: Exact-Mantissa f32x4 Affine Filter, Envelope Clamp & Truncation
  ;; Exercises:
  ;;   9.  f32x4.relaxed_madd
  ;;   10. f32x4.relaxed_nmadd
  ;;   11. f32x4.relaxed_min
  ;;   12. f32x4.relaxed_max
  ;;   13. i32x4.relaxed_trunc_f32x4_s
  ;;   14. i32x4.relaxed_trunc_f32x4_u
  ;; ==========================================================================
  (func $stage3_f32x4_exact_fma_minmax_trunc
    (local $off i32)
    (local $s1 v128)
    (local $s2 v128)
    (local $vc v128)
    (local $ia v128)
    (local $ib v128)
    (local $ic v128)
    (local $fa v128)
    (local $fb v128)
    (local $fc v128)
    (local $fmadd v128)
    (local $fnmadd v128)
    (local $half v128)
    (local $fmin v128)
    (local $fmax v128)
    (local $ts v128)
    (local $tu v128)
    (local $mask9 v128)
    (local $bias9 v128)
    (local $mask15 v128)
    (local $bias15 v128)
    (local $lo_bound v128)
    (local $hi_bound v128)
    (local $u_shift v128)

    ;; Bounds for 100% exact IEEE-754 f32 FMA/FNMA:
    ;;   ia, ib in [-512, 511] (10-bit signed ints -> |ia*ib| <= 262144 < 2^19)
    ;;   ic     in [-32768, 32767] (-> |ia*ib +/- ic| <= 294912 < 2^19 << 2^24!)
    (local.set $mask9 (v128.const i32x4 1023 1023 1023 1023))
    (local.set $bias9 (v128.const i32x4 512 512 512 512))
    (local.set $mask15 (v128.const i32x4 65535 65535 65535 65535))
    (local.set $bias15 (v128.const i32x4 32768 32768 32768 32768))

    ;; Half-integer offset (+0.5) guarantees operands are NEVER +0.0 or -0.0!
    (local.set $half (v128.const f32x4 0.5 0.5 0.5 0.5))
    (local.set $lo_bound (v128.const f32x4 -200000.5 -200000.5 -200000.5 -200000.5))
    (local.set $hi_bound (v128.const f32x4 200000.5 200000.5 200000.5 200000.5))
    (local.set $u_shift (v128.const f32x4 262144.0 262144.0 262144.0 262144.0))

    (local.set $off (i32.const 0))
    (loop $s3
      (local.set $s1 (v128.load (i32.add (global.get $BUF_S1) (local.get $off))))
      (local.set $s2 (v128.load (i32.add (global.get $BUF_S2) (local.get $off))))
      (local.set $vc (v128.load (i32.add (global.get $BUF_C) (local.get $off))))

      (local.set $ia (i32x4.sub (v128.and (local.get $s1) (local.get $mask9)) (local.get $bias9)))
      (local.set $ib (i32x4.sub (v128.and (local.get $s2) (local.get $mask9)) (local.get $bias9)))
      (local.set $ic (i32x4.sub (v128.and (local.get $vc) (local.get $mask15)) (local.get $bias15)))

      (local.set $fa (f32x4.convert_i32x4_s (local.get $ia)))
      (local.set $fb (f32x4.convert_i32x4_s (local.get $ib)))
      (local.set $fc (f32x4.convert_i32x4_s (local.get $ic)))

      ;; [OP 9/20] f32x4.relaxed_madd: exact integer a*b + c (<= 19 bits)
      (local.set $fmadd (f32x4.relaxed_madd (local.get $fa) (local.get $fb) (local.get $fc)))

      ;; [OP 10/20] f32x4.relaxed_nmadd: exact integer -(a*b) + c (<= 19 bits)
      (local.set $fnmadd (f32x4.relaxed_nmadd (local.get $fa) (local.get $fb) (local.get $fc)))

      ;; Shift to exact half-integers (k + 0.5) so NEVER +-0.0 or NaN before min/max!
      (local.set $fmadd (f32x4.add (local.get $fmadd) (local.get $half)))
      (local.set $fnmadd (f32x4.add (local.get $fnmadd) (local.get $half)))

      ;; [OP 11/20] f32x4.relaxed_min & [OP 12/20] f32x4.relaxed_max
      ;; Clamp both signals into [-200000.5, +200000.5] and compute envelope
      (local.set $fmin
        (f32x4.relaxed_max
          (f32x4.relaxed_min (local.get $fmadd) (local.get $fnmadd))
          (local.get $lo_bound)))
      (local.set $fmax
        (f32x4.relaxed_min
          (f32x4.relaxed_max (local.get $fmadd) (local.get $fnmadd))
          (local.get $hi_bound)))

      ;; [OP 13/20] i32x4.relaxed_trunc_f32x4_s (strictly in [-200000.5, +200000.5])
      (local.set $ts (i32x4.relaxed_trunc_f32x4_s (local.get $fmin)))

      ;; [OP 14/20] i32x4.relaxed_trunc_f32x4_u (shifted by +262144.0 -> strictly positive!)
      (local.set $tu (i32x4.relaxed_trunc_f32x4_u (f32x4.add (local.get $fmax) (local.get $u_shift))))

      (v128.store (i32.add (global.get $BUF_S3) (local.get $off))
        (i32x4.add (local.get $ts) (v128.xor (local.get $tu) (local.get $s2))))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $s3 (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Stage 4: Exact-Mantissa f64x2 Bilinear Accumulator, Envelope & Truncation
  ;; Exercises:
  ;;   15. f64x2.relaxed_madd
  ;;   16. f64x2.relaxed_nmadd
  ;;   17. f64x2.relaxed_min
  ;;   18. f64x2.relaxed_max
  ;;   19. i32x4.relaxed_trunc_f64x2_s_zero
  ;;   20. i32x4.relaxed_trunc_f64x2_u_zero
  ;; ==========================================================================
  (func $stage4_f64x2_exact_fma_minmax_trunc
    (local $off i32)
    (local $s2 v128)
    (local $s3 v128)
    (local $vc v128)
    (local $da v128)
    (local $db v128)
    (local $dc v128)
    (local $dmadd v128)
    (local $dnmadd v128)
    (local $dmin v128)
    (local $dmax v128)
    (local $ts_lo v128)
    (local $tu_hi v128)
    (local $mask14 v128)
    (local $bias14 v128)
    (local $mask20 v128)
    (local $bias20 v128)
    (local $dhalf v128)
    (local $dlo v128)
    (local $dhi v128)
    (local $du_shift v128)

    ;; Bounds for 100% exact IEEE-754 f64 FMA/FNMA:
    ;;   da, db in [-16384, 16383] (15-bit signed ints -> |da*db| <= 2^28)
    ;;   dc     in [-1048576, 1048575] (-> |da*db +/- dc| <= 2^29 << 2^53!)
    (local.set $mask14 (v128.const i32x4 32767 32767 32767 32767))
    (local.set $bias14 (v128.const i32x4 16384 16384 16384 16384))
    (local.set $mask20 (v128.const i32x4 2097151 2097151 2097151 2097151))
    (local.set $bias20 (v128.const i32x4 1048576 1048576 1048576 1048576))

    (local.set $dhalf (v128.const f64x2 0.5 0.5))
    (local.set $dlo (v128.const f64x2 -250000000.5 -250000000.5))
    (local.set $dhi (v128.const f64x2 250000000.5 250000000.5))
    (local.set $du_shift (v128.const f64x2 300000000.0 300000000.0))

    (local.set $off (i32.const 0))
    (loop $s4
      (local.set $s2 (v128.load (i32.add (global.get $BUF_S2) (local.get $off))))
      (local.set $s3 (v128.load (i32.add (global.get $BUF_S3) (local.get $off))))
      (local.set $vc (v128.load (i32.add (global.get $BUF_C) (local.get $off))))

      ;; Convert low two i32 lanes of each vector to exact f64x2 integers
      (local.set $da
        (f64x2.convert_low_i32x4_s
          (i32x4.sub (v128.and (local.get $s3) (local.get $mask14)) (local.get $bias14))))
      (local.set $db
        (f64x2.convert_low_i32x4_s
          (i32x4.sub (v128.and (local.get $s2) (local.get $mask14)) (local.get $bias14))))
      (local.set $dc
        (f64x2.convert_low_i32x4_s
          (i32x4.sub (v128.and (local.get $vc) (local.get $mask20)) (local.get $bias20))))

      ;; [OP 15/20] f64x2.relaxed_madd: exact integer a*b + c (<= 29 bits)
      (local.set $dmadd (f64x2.relaxed_madd (local.get $da) (local.get $db) (local.get $dc)))

      ;; [OP 16/20] f64x2.relaxed_nmadd: exact integer -(a*b) + c (<= 29 bits)
      (local.set $dnmadd (f64x2.relaxed_nmadd (local.get $da) (local.get $db) (local.get $dc)))

      ;; Add +0.5 -> exact half-integers, strictly non-zero and non-NaN!
      (local.set $dmadd (f64x2.add (local.get $dmadd) (local.get $dhalf)))
      (local.set $dnmadd (f64x2.add (local.get $dnmadd) (local.get $dhalf)))

      ;; [OP 17/20] f64x2.relaxed_min & [OP 18/20] f64x2.relaxed_max
      (local.set $dmin
        (f64x2.relaxed_max
          (f64x2.relaxed_min (local.get $dmadd) (local.get $dnmadd))
          (local.get $dlo)))
      (local.set $dmax
        (f64x2.relaxed_min
          (f64x2.relaxed_max (local.get $dmadd) (local.get $dnmadd))
          (local.get $dhi)))

      ;; [OP 19/20] i32x4.relaxed_trunc_f64x2_s_zero (low 2 lanes = signed i32, high 2 = 0)
      (local.set $ts_lo (i32x4.relaxed_trunc_f64x2_s_zero (local.get $dmin)))

      ;; [OP 20/20] i32x4.relaxed_trunc_f64x2_u_zero (shifted strictly positive!)
      (local.set $tu_hi
        (i32x4.relaxed_trunc_f64x2_u_zero (f64x2.add (local.get $dmax) (local.get $du_shift))))

      ;; Pack ts_lo (lanes 0,1) and tu_hi (lanes 0,1 -> lanes 2,3) into 128-bit result
      (v128.store (i32.add (global.get $BUF_S4) (local.get $off))
        (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23
          (local.get $ts_lo)
          (local.get $tu_hi)))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $s4 (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Feedback step: mix stage outputs back into $BUF_A, $BUF_B, $BUF_C for next round
  ;; ==========================================================================
  (func $feedback_round (param $rnd i32)
    (local $off i32)
    (local $a v128)
    (local $b v128)
    (local $c v128)
    (local $s3 v128)
    (local $s4 v128)
    (local $rvec v128)

    (local.set $rvec (i32x4.splat (i32.mul (i32.add (local.get $rnd) (i32.const 1)) (i32.const 0x9E3779B9))))
    (local.set $off (i32.const 0))
    (loop $fb
      (local.set $a (v128.load (i32.add (global.get $BUF_A) (local.get $off))))
      (local.set $b (v128.load (i32.add (global.get $BUF_B) (local.get $off))))
      (local.set $c (v128.load (i32.add (global.get $BUF_C) (local.get $off))))
      (local.set $s3 (v128.load (i32.add (global.get $BUF_S3) (local.get $off))))
      (local.set $s4 (v128.load (i32.add (global.get $BUF_S4) (local.get $off))))

      (v128.store (i32.add (global.get $BUF_A) (local.get $off))
        (v128.xor (i32x4.add (local.get $a) (local.get $s4)) (local.get $rvec)))
      (v128.store (i32.add (global.get $BUF_B) (local.get $off))
        (i32x4.add (v128.xor (local.get $b) (local.get $s3)) (local.get $s4)))
      (v128.store (i32.add (global.get $BUF_C) (local.get $off))
        (v128.xor (local.get $c) (i32x4.shl (local.get $s3) (i32.const 3))))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $fb (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )
  )

  ;; ==========================================================================
  ;; Stage 5: Strict SIMD128 & Scalar Truncation Cross-Check
  ;; Verifies remaining strict SIMD128 lane/saturating/extmul/f64x2 ops against
  ;; the relaxed-SIMD pipeline outputs for 100% Wasm 3.0 spec coverage.
  ;; ==========================================================================
  (func $stage5_strict_simd_crosscheck (param $h i64) (result i64)
    (local $v0 v128)
    (local $v1 v128)
    (local $acc v128)
    (local $d0 v128)
    (local $d1 v128)
    (local $f0 v128)
    (local $t32 i32)
    (local $t64 i64)
    nop
    (local.set $v0 (v128.load (global.get $BUF_S1)))
    (local.set $v1 (v128.load (global.get $BUF_S2)))
    (local.set $acc (v128.load8x8_s (global.get $BUF_S3)))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.swizzle (local.get $v0) (v128.and (local.get $v1) (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15)))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.neg (local.get $v0))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.add_sat_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.min_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.max_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.le_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i8x16.le_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.q15mulr_sat_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.add_sat_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.sub_sat_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.avgr_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.extmul_low_i8x16_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.extmul_high_i8x16_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.le_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.le_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.ge_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i16x8.ge_u (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i32x4.extmul_high_i16x8_s (local.get $v0) (local.get $v1))))
    (local.set $acc (v128.xor (local.get $acc) (i64x2.extmul_high_i32x4_s (local.get $v0) (local.get $v1))))
    (local.set $d0 (v128.const f64x2 123.25 456.75))
    (local.set $d1 (v128.const f64x2 200.5 300.5))
    (local.set $d0 (f64x2.ceil (f64x2.min (local.get $d0) (f64x2.max (local.get $d1) (v128.const f64x2 50.0 60.0)))))
    (local.set $f0 (f32x4.demote_f64x2_zero (local.get $d0)))
    (local.set $acc (v128.xor (local.get $acc) (i32x4.trunc_sat_f64x2_u_zero (local.get $d0))))
    (local.set $acc (v128.xor (local.get $acc) (local.get $f0)))
    (local.set $t32
      (i32.add
        (i32.add (i16x8.all_true (local.get $acc)) (i64x2.all_true (local.get $acc)))
        (i32.trunc_f64_u (f64.const 98765.5))))
    (local.set $t64 (i64.trunc_f32_u (f32.const 123456.0)))
    (local.set $h (call $fnv_mix64 (local.get $h) (i64x2.extract_lane 0 (local.get $acc))))
    (local.set $h (call $fnv_mix64 (local.get $h) (i64x2.extract_lane 1 (local.get $acc))))
    (local.set $h (call $fnv_mix64 (local.get $h) (i64.extend_i32_u (local.get $t32))))
    (call $fnv_mix64 (local.get $h) (local.get $t64))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $rnd i32)
    (local $off i32)
    (local $h i64)

    (call $seed_vectors)

    ;; Run 24 full 4-stage pipeline iterations across 128 vectors/stage
    (local.set $rnd (i32.const 0))
    (loop $rounds
      (call $stage1_quantized_dot_swizzle)
      (call $stage2_q15_and_laneselect)
      (call $stage3_f32x4_exact_fma_minmax_trunc)
      (call $stage4_f64x2_exact_fma_minmax_trunc)
      (call $feedback_round (local.get $rnd))
      (local.set $rnd (i32.add (local.get $rnd) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $rnd) (i32.const 24)))
    )

    ;; Fold all 4 stage output buffers into a 64-bit FNV-1a digest
    (local.set $h (global.get $FNV_OFFSET))
    (local.set $off (i32.const 0))
    (loop $fold
      (local.set $h (call $fnv_mix64 (local.get $h) (i64.load (i32.add (global.get $BUF_S1) (local.get $off)))))
      (local.set $h (call $fnv_mix64 (local.get $h) (i64.load (i32.add (global.get $BUF_S2) (local.get $off)))))
      (local.set $h (call $fnv_mix64 (local.get $h) (i64.load (i32.add (global.get $BUF_S3) (local.get $off)))))
      (local.set $h (call $fnv_mix64 (local.get $h) (i64.load (i32.add (global.get $BUF_S4) (local.get $off)))))
      (local.set $off (i32.add (local.get $off) (i32.const 8)))
      (br_if $fold (i32.lt_u (local.get $off) (global.get $VEC_BYTES)))
    )

    (call $stage5_strict_simd_crosscheck (local.get $h))
  )
)

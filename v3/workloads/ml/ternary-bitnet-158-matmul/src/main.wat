(module
  ;; BitNet b1.58 Ternary {-1, 0, +1} Linear Projection Pipeline (Wasm 3.0 WAT)
  ;;
  ;; Features actively exercised:
  ;;   - relaxed-simd   (i8x16.relaxed_swizzle, i8x16.relaxed_laneselect,
  ;;                     i32x4.relaxed_laneselect, i32x4.relaxed_dot_i8x16_i7x16_add_s)
  ;;   - simd128        (v128.load, i8x16.abs, i8x16.eq, i16x8.extend_*_i8x16_s,
  ;;                     i32x4.extadd_pairwise_i16x8_s, i32x4.add/sub)
  ;;   - branch-hinting (@metadata.code.branch_hint on hot loops and cold guards)
  ;;   - extended-const (i32.add / i32.mul constant expressions for arena layout)
  ;;
  ;; Architecture:
  ;;   1. Per-token Absmax INT8 activation quantization (X_raw[24x256] -> X_q8)
  ;;   2. Layer 1 (2-bit packed ternary, 4 trits/byte):
  ;;        H_acc[24x320] = X_q8[24x256] @ W_up_2bit[320x256]^T
  ;;        Pure conditional negate-add via relaxed_swizzle + relaxed_laneselect
  ;;        with ZERO weight multiplications.
  ;;   3. Squared-ReLU activation (BitNet b1.58 FFN nonlinearity) + Absmax INT8 requant
  ;;   4. Layer 2 (base-3 TQ1_0 packed ternary, 5 trits/byte = 1.60 bits/weight):
  ;;        Y_out[24x256] = H_q8[24x320] @ W_down_b3[256x320]^T + residual
  ;;        Decoded via 243-entry trit LUT and accumulated with deterministic
  ;;        {0,1}-masked i32x4.relaxed_dot_i8x16_i7x16_add_s (pos - neg).
  ;;   5. Deterministic 64-bit FNV-1a digest over output activations.

  (memory (export "memory") 8)

  ;; Dimensions (extended-const computed sizes & offsets)
  (global $T i32 (i32.const 24))
  (global $D_IN i32 (i32.const 256))
  (global $D_MID i32 (i32.const 320))
  (global $D_OUT i32 (i32.const 256))

  ;; Arena offsets via Wasm 3.0 extended-const expressions
  (global $LUT_B3_OFF i32 (i32.const 0))                                       ;; 243 * 8 = 1944 B
  (global $X_RAW_OFF i32 (i32.mul (i32.const 4) (i32.const 1024)))             ;; 4096 (24*256*2 = 12288 B)
  (global $X_Q8_OFF i32 (i32.add (i32.mul (i32.const 4) (i32.const 1024))
                                 (i32.mul (i32.const 24) (i32.const 512))))    ;; 16384 (24*256 = 6144 B)
  (global $X_SCALE_OFF i32 (i32.add (i32.const 16384) (i32.const 6144)))       ;; 22528 (24*4 = 96 B)
  (global $W_UP_OFF i32 (i32.mul (i32.const 24) (i32.const 1024)))             ;; 24576 (320*64 = 20480 B)
  (global $H_ACC_OFF i32 (i32.add (i32.mul (i32.const 24) (i32.const 1024))
                                  (i32.mul (i32.const 24) (i32.const 1024))))  ;; 49152 (24*320*4 = 30720 B)
  (global $H_Q8_OFF i32 (i32.mul (i32.const 80) (i32.const 1024)))             ;; 81920 (24*320 = 7680 B)
  (global $H_SCALE_OFF i32 (i32.add (i32.const 81920) (i32.const 7680)))       ;; 89600 (24*4 = 96 B)
  (global $W_DN_OFF i32 (i32.mul (i32.const 92) (i32.const 1024)))             ;; 94208 (256*64 = 16384 B)
  (global $POS_IND_OFF i32 (i32.mul (i32.const 112) (i32.const 1024)))         ;; 114688 (320 B)
  (global $NEG_IND_OFF i32 (i32.add (i32.mul (i32.const 112) (i32.const 1024))
                                    (i32.const 512)))                          ;; 115200 (320 B)
  (global $Y_OUT_OFF i32 (i32.mul (i32.const 116) (i32.const 1024)))           ;; 118784 (24*256*4 = 24576 B)

  ;; PRNG state (reset on every benchmark call for strict idempotency)
  (global $rng (mut i64) (i64.const 0))

  ;; SplitMix64 deterministic generator
  (func $next_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
        (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
        (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; Build base-3 TQ1_0 lookup table: entry[v] = 5 signed trits in {-1, 0, +1}
  ;; Encoding: v = sum_{j=0..4} (t_j + 1) * 3^j  for v in [0, 242]
  (func $init_base3_lut
    (local $v i32)
    (local $rem i32)
    (local $j i32)
    (local $base i32)
    (local $digit i32)

    (local.set $v (i32.const 0))
    (loop $vloop
      (local.set $rem (local.get $v))
      (local.set $base (i32.add (global.get $LUT_B3_OFF) (i32.shl (local.get $v) (i32.const 3))))
      (local.set $j (i32.const 0))
      (loop $jloop
        (local.set $digit (i32.rem_u (local.get $rem) (i32.const 3)))
        (local.set $rem (i32.div_u (local.get $rem) (i32.const 3)))
        ;; digit 0 -> -1, 1 -> 0, 2 -> +1
        (i32.store8 (i32.add (local.get $base) (local.get $j)) (i32.sub (local.get $digit) (i32.const 1)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $jloop (i32.lt_u (local.get $j) (i32.const 5)))
      )
      (local.set $v (i32.add (local.get $v) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $vloop (i32.lt_u (local.get $v) (i32.const 243)))
    )
  )

  ;; Generate realistic BitNet b1.58 inputs + 2-bit packed W_up + base-3 packed W_down
  (func $init_tensors
    (local $i i32)
    (local $j i32)
    (local $r i64)
    (local $byte i32)
    (local $code i32)
    (local $trit i32)
    (local $pow3 i32)
    (local $acc i32)
    (local $n_raw i32)
    (local $n_wup i32)
    (local $n_wdn i32)

    (global.set $rng (i64.const 0x158b17ae70001337))

    ;; 1. Input hidden states X_raw[24 x 256] as i16 in [-2048, +2047]
    (local.set $n_raw (i32.mul (global.get $T) (global.get $D_IN)))
    (local.set $i (i32.const 0))
    (loop $xloop
      (local.set $r (call $next_u64))
      ;; Mix two sinusoidal/hash components for realistic token variation
      (i32.store16
        (i32.add (global.get $X_RAW_OFF) (i32.shl (local.get $i) (i32.const 1)))
        (i32.sub (i32.and (i32.wrap_i64 (local.get $r)) (i32.const 4095)) (i32.const 2048)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $xloop (i32.lt_u (local.get $i) (local.get $n_raw)))
    )

    ;; 2. 2-bit packed ternary W_up[320 x 256] -> 320 * 64 = 20480 bytes
    ;;    4 trits/byte: 00 -> 0, 01 -> +1, 10 -> -1 (approx 34% +1, 34% -1, 32% 0)
    (local.set $n_wup (i32.mul (global.get $D_MID) (i32.shr_u (global.get $D_IN) (i32.const 2))))
    (local.set $i (i32.const 0))
    (loop $wup_loop
      (local.set $r (call $next_u64))
      (local.set $byte (i32.const 0))
      (local.set $j (i32.const 0))
      (loop $wup_pack
        (local.set $trit (i32.rem_u (i32.and (i32.wrap_i64 (local.get $r)) (i32.const 255)) (i32.const 3)))
        (local.set $r (i64.shr_u (local.get $r) (i64.const 8)))
        ;; trit: 0 -> code 0 (0), 1 -> code 1 (+1), 2 -> code 2 (-1)
        (local.set $byte
          (i32.or (local.get $byte) (i32.shl (local.get $trit) (i32.shl (local.get $j) (i32.const 1)))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $wup_pack (i32.lt_u (local.get $j) (i32.const 4)))
      )
      (i32.store8 (i32.add (global.get $W_UP_OFF) (local.get $i)) (local.get $byte))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $wup_loop (i32.lt_u (local.get $i) (local.get $n_wup)))
    )

    ;; 3. Base-3 TQ1_0 packed ternary W_down[256 x 320] -> 256 * 64 = 16384 bytes
    ;;    5 trits/byte: value in [0, 242] = sum_{j=0..4} d_j * 3^j, d_j in {0, 1, 2} -> {-1, 0, +1}
    (local.set $n_wdn (i32.mul (global.get $D_OUT) (i32.div_u (global.get $D_MID) (i32.const 5))))
    (local.set $i (i32.const 0))
    (loop $wdn_loop
      (local.set $r (call $next_u64))
      (local.set $acc (i32.const 0))
      (local.set $pow3 (i32.const 1))
      (local.set $j (i32.const 0))
      (loop $wdn_pack
        (local.set $code (i32.rem_u (i32.and (i32.wrap_i64 (local.get $r)) (i32.const 255)) (i32.const 3)))
        (local.set $r (i64.shr_u (local.get $r) (i64.const 8)))
        (local.set $acc (i32.add (local.get $acc) (i32.mul (local.get $code) (local.get $pow3))))
        (local.set $pow3 (i32.mul (local.get $pow3) (i32.const 3)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $wdn_pack (i32.lt_u (local.get $j) (i32.const 5)))
      )
      (i32.store8 (i32.add (global.get $W_DN_OFF) (local.get $i)) (local.get $acc))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $wdn_loop (i32.lt_u (local.get $i) (local.get $n_wdn)))
    )
  )

  ;; Per-token Absmax INT8 activation quantization: i16[T x D] -> i8[T x D] + scale[T]
  (func $absmax_quantize_i16_to_i8
    (param $src i32) (param $dst i32) (param $scales i32) (param $rows i32) (param $cols i32)
    (local $r i32)
    (local $c i32)
    (local $row_src i32)
    (local $row_dst i32)
    (local $vmax v128)
    (local $v v128)
    (local $absmax i32)
    (local $val i32)
    (local $q i32)

    (local.set $r (i32.const 0))
    (loop $rloop
      (local.set $row_src (i32.add (local.get $src) (i32.shl (i32.mul (local.get $r) (local.get $cols)) (i32.const 1))))
      (local.set $row_dst (i32.add (local.get $dst) (i32.mul (local.get $r) (local.get $cols))))

      ;; SIMD128 absmax reduction (8 x i16 per step)
      (local.set $vmax (v128.const i16x8 0 0 0 0 0 0 0 0))
      (local.set $c (i32.const 0))
      (loop $maxloop
        (local.set $v (i16x8.abs (v128.load (i32.add (local.get $row_src) (i32.shl (local.get $c) (i32.const 1))))))
        (local.set $vmax (i16x8.max_s (local.get $vmax) (local.get $v)))
        (local.set $c (i32.add (local.get $c) (i32.const 8)))
        (@metadata.code.branch_hint "\01")
        (br_if $maxloop (i32.lt_u (local.get $c) (local.get $cols)))
      )

      ;; Horizontal max across 8 i16 lanes
      (local.set $vmax (i16x8.max_s (local.get $vmax) (i8x16.shuffle 8 9 10 11 12 13 14 15 0 1 2 3 4 5 6 7 (local.get $vmax) (local.get $vmax))))
      (local.set $vmax (i16x8.max_s (local.get $vmax) (i8x16.shuffle 4 5 6 7 0 1 2 3 0 1 2 3 4 5 6 7 (local.get $vmax) (local.get $vmax))))
      (local.set $vmax (i16x8.max_s (local.get $vmax) (i8x16.shuffle 2 3 0 1 0 1 2 3 0 1 2 3 4 5 6 7 (local.get $vmax) (local.get $vmax))))
      (local.set $absmax (i16x8.extract_lane_s 0 (local.get $vmax)))

      ;; Cold branch guard: zero activation row
      (@metadata.code.branch_hint "\00")
      (if (i32.le_s (local.get $absmax) (i32.const 0))
        (then (local.set $absmax (i32.const 1)))
      )
      (i32.store (i32.add (local.get $scales) (i32.shl (local.get $r) (i32.const 2))) (local.get $absmax))

      ;; Quantize: q = clamp((val * 127) / absmax, -127, 127)
      (local.set $c (i32.const 0))
      (loop $qloop
        (local.set $val (i32.load16_s (i32.add (local.get $row_src) (i32.shl (local.get $c) (i32.const 1)))))
        (local.set $q (i32.div_s (i32.mul (local.get $val) (i32.const 127)) (local.get $absmax)))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_s (local.get $q) (i32.const 127))
          (then (local.set $q (i32.const 127)))
        )
        (@metadata.code.branch_hint "\00")
        (if (i32.lt_s (local.get $q) (i32.const -127))
          (then (local.set $q (i32.const -127)))
        )
        (i32.store8 (i32.add (local.get $row_dst) (local.get $c)) (local.get $q))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $qloop (i32.lt_u (local.get $c) (local.get $cols)))
      )

      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $rloop (i32.lt_u (local.get $r) (local.get $rows)))
    )
  )

  ;; Layer 1: BitNet b1.58 2-bit packed ternary matmul (ZERO weight multiplications!)
  ;; Computes H_acc[T x D_MID] = X_q8[T x D_IN] @ W_up_2bit[D_MID x D_IN]^T
  ;;
  ;; For every 16 weights (4 packed bytes):
  ;;   1. Unpack 4 bytes -> 16 2-bit codes via i8x16.relaxed_swizzle + lane shift/mask
  ;;   2. Build full-lane 0x00/0xFF masks for w==+1 (code 1) and w==-1 (code 2)
  ;;   3. Conditional negate-add via i8x16.relaxed_laneselect(x, 0, mask)
  ;;   4. Widen i8x16 -> i16x8 -> i32x4 pairwise add and subtract neg from pos
  (func $bitnet_matmul_2bit
    (local $t i32)
    (local $n i32)
    (local $k i32)
    (local $x_row i32)
    (local $w_row i32)
    (local $out_row i32)
    (local $packed32 i32)
    (local $v_raw v128)
    (local $v_b0 v128)
    (local $v_b1 v128)
    (local $v_b2 v128)
    (local $v_b3 v128)
    (local $codes v128)
    (local $x_vec v128)
    (local $pos_mask v128)
    (local $neg_mask v128)
    (local $pos_sel v128)
    (local $neg_sel v128)
    (local $acc_pos v128)
    (local $acc_neg v128)
    (local $diff v128)
    (local $sum i32)
    (local $zero v128)
    (local $c_one v128)
    (local $c_two v128)
    (local $c_mask3 v128)
    (local $swiz_rep v128)
    (local $m_lane0 v128)
    (local $m_lane1 v128)
    (local $m_lane2 v128)

    (local.set $zero (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))
    (local.set $c_one (v128.const i8x16 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1))
    (local.set $c_two (v128.const i8x16 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2))
    (local.set $c_mask3 (v128.const i8x16 3 3 3 3 3 3 3 3 3 3 3 3 3 3 3 3))
    ;; Replicate each of the 4 low bytes 4 times across the 16 lanes (all indices in 0..3)
    (local.set $swiz_rep (v128.const i8x16 0 0 0 0 1 1 1 1 2 2 2 2 3 3 3 3))
    ;; Lane-position masks for selecting shift 0, 2, 4, 6 (strictly 0x00/0xFF per lane)
    (local.set $m_lane0 (v128.const i8x16 0xff 0 0 0 0xff 0 0 0 0xff 0 0 0 0xff 0 0 0))
    (local.set $m_lane1 (v128.const i8x16 0 0xff 0 0 0 0xff 0 0 0 0xff 0 0 0 0xff 0 0))
    (local.set $m_lane2 (v128.const i8x16 0 0 0xff 0 0 0 0xff 0 0 0 0xff 0 0 0 0xff 0))

    (local.set $t (i32.const 0))
    (loop $tloop
      (local.set $x_row (i32.add (global.get $X_Q8_OFF) (i32.mul (local.get $t) (global.get $D_IN))))
      (local.set $out_row (i32.add (global.get $H_ACC_OFF) (i32.shl (i32.mul (local.get $t) (global.get $D_MID)) (i32.const 2))))

      (local.set $n (i32.const 0))
      (loop $nloop
        ;; W_up row stride = D_IN / 4 = 64 bytes
        (local.set $w_row (i32.add (global.get $W_UP_OFF) (i32.shl (local.get $n) (i32.const 6))))
        (local.set $acc_pos (v128.const i32x4 0 0 0 0))
        (local.set $acc_neg (v128.const i32x4 0 0 0 0))

        (local.set $k (i32.const 0))
        (loop $kloop
          ;; Load 4 packed weight bytes -> 16 ternary codes
          (local.set $packed32 (i32.load (i32.add (local.get $w_row) (i32.shr_u (local.get $k) (i32.const 2)))))
          (local.set $v_raw (i32x4.replace_lane 0 (local.get $zero) (local.get $packed32)))
          ;; Broadcast bytes [b0,b0,b0,b0, b1,b1,b1,b1, b2,b2,b2,b2, b3,b3,b3,b3] via relaxed_swizzle
          (local.set $v_b0 (i8x16.relaxed_swizzle (local.get $v_raw) (local.get $swiz_rep)))
          (local.set $v_b1 (i8x16.shr_u (local.get $v_b0) (i32.const 2)))
          (local.set $v_b2 (i8x16.shr_u (local.get $v_b0) (i32.const 4)))
          (local.set $v_b3 (i8x16.shr_u (local.get $v_b0) (i32.const 6)))

          ;; Assemble 16 unpacked 2-bit codes using relaxed_laneselect
          (local.set $codes
            (i8x16.relaxed_laneselect
              (local.get $v_b0)
              (i8x16.relaxed_laneselect
                (local.get $v_b1)
                (i8x16.relaxed_laneselect (local.get $v_b2) (local.get $v_b3) (local.get $m_lane2))
                (local.get $m_lane1))
              (local.get $m_lane0)))
          (local.set $codes (v128.and (local.get $codes) (local.get $c_mask3)))

          ;; Load 16 INT8 activations
          (local.set $x_vec (v128.load (i32.add (local.get $x_row) (local.get $k))))

          ;; Conditional negate-add (zero multiplies!)
          (local.set $pos_mask (i8x16.eq (local.get $codes) (local.get $c_one)))
          (local.set $neg_mask (i8x16.eq (local.get $codes) (local.get $c_two)))
          (local.set $pos_sel (i8x16.relaxed_laneselect (local.get $x_vec) (local.get $zero) (local.get $pos_mask)))
          (local.set $neg_sel (i8x16.relaxed_laneselect (local.get $x_vec) (local.get $zero) (local.get $neg_mask)))

          ;; Pairwise widen i8 -> i16 -> i32 add-sub accumulation
          (local.set $acc_pos
            (i32x4.add (local.get $acc_pos)
              (i32x4.add
                (i32x4.extadd_pairwise_i16x8_s (i16x8.extend_low_i8x16_s (local.get $pos_sel)))
                (i32x4.extadd_pairwise_i16x8_s (i16x8.extend_high_i8x16_s (local.get $pos_sel))))))
          (local.set $acc_neg
            (i32x4.add (local.get $acc_neg)
              (i32x4.add
                (i32x4.extadd_pairwise_i16x8_s (i16x8.extend_low_i8x16_s (local.get $neg_sel)))
                (i32x4.extadd_pairwise_i16x8_s (i16x8.extend_high_i8x16_s (local.get $neg_sel))))))

          (local.set $k (i32.add (local.get $k) (i32.const 16)))
          (@metadata.code.branch_hint "\01")
          (br_if $kloop (i32.lt_u (local.get $k) (global.get $D_IN)))
        )

        (local.set $diff (i32x4.sub (local.get $acc_pos) (local.get $acc_neg)))
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $diff)) (i32x4.extract_lane 1 (local.get $diff)))
            (i32.add (i32x4.extract_lane 2 (local.get $diff)) (i32x4.extract_lane 3 (local.get $diff)))))
        (i32.store (i32.add (local.get $out_row) (i32.shl (local.get $n) (i32.const 2))) (local.get $sum))

        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $nloop (i32.lt_u (local.get $n) (global.get $D_MID)))
      )

      (local.set $t (i32.add (local.get $t) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $tloop (i32.lt_u (local.get $t) (global.get $T)))
    )
  )

  ;; Squared-ReLU nonlinearity + per-token Absmax INT8 requantization on H_acc[T x D_MID]
  (func $relu2_and_requantize
    (local $t i32)
    (local $j i32)
    (local $acc_row i32)
    (local $q_row i32)
    (local $v v128)
    (local $mask v128)
    (local $zero v128)
    (local $vmax v128)
    (local $absmax i32)
    (local $val i32)
    (local $q i32)

    (local.set $zero (v128.const i32x4 0 0 0 0))
    (local.set $t (i32.const 0))
    (loop $tloop
      (local.set $acc_row (i32.add (global.get $H_ACC_OFF) (i32.shl (i32.mul (local.get $t) (global.get $D_MID)) (i32.const 2))))
      (local.set $q_row (i32.add (global.get $H_Q8_OFF) (i32.mul (local.get $t) (global.get $D_MID))))

      ;; Apply ReLU^2 in-place via i32x4.relaxed_laneselect + track absmax
      (local.set $vmax (local.get $zero))
      (local.set $j (i32.const 0))
      (loop $r2loop
        (local.set $v (v128.load (i32.add (local.get $acc_row) (i32.shl (local.get $j) (i32.const 2)))))
        (local.set $mask (i32x4.gt_s (local.get $v) (local.get $zero)))
        (local.set $v (i32x4.relaxed_laneselect (local.get $v) (local.get $zero) (local.get $mask)))
        ;; Scale before squaring to prevent i32 overflow: (v >> 4)^2
        (local.set $v (i32x4.shr_u (local.get $v) (i32.const 4)))
        (local.set $v (i32x4.mul (local.get $v) (local.get $v)))
        (v128.store (i32.add (local.get $acc_row) (i32.shl (local.get $j) (i32.const 2))) (local.get $v))
        (local.set $vmax (i32x4.max_s (local.get $vmax) (local.get $v)))
        (local.set $j (i32.add (local.get $j) (i32.const 4)))
        (@metadata.code.branch_hint "\01")
        (br_if $r2loop (i32.lt_u (local.get $j) (global.get $D_MID)))
      )

      (local.set $absmax (i32x4.extract_lane 0 (local.get $vmax)))
      (local.set $val (i32x4.extract_lane 1 (local.get $vmax)))
      (if (i32.gt_s (local.get $val) (local.get $absmax)) (then (local.set $absmax (local.get $val))))
      (local.set $val (i32x4.extract_lane 2 (local.get $vmax)))
      (if (i32.gt_s (local.get $val) (local.get $absmax)) (then (local.set $absmax (local.get $val))))
      (local.set $val (i32x4.extract_lane 3 (local.get $vmax)))
      (if (i32.gt_s (local.get $val) (local.get $absmax)) (then (local.set $absmax (local.get $val))))

      (@metadata.code.branch_hint "\00")
      (if (i32.le_s (local.get $absmax) (i32.const 0))
        (then (local.set $absmax (i32.const 1)))
      )
      (i32.store (i32.add (global.get $H_SCALE_OFF) (i32.shl (local.get $t) (i32.const 2))) (local.get $absmax))

      ;; Quantize positive ReLU^2 activations into [0, 127]
      (local.set $j (i32.const 0))
      (loop $qloop
        (local.set $val (i32.load (i32.add (local.get $acc_row) (i32.shl (local.get $j) (i32.const 2)))))
        (local.set $q (i32.div_u (i32.mul (local.get $val) (i32.const 127)) (local.get $absmax)))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $q) (i32.const 127))
          (then (local.set $q (i32.const 127)))
        )
        (i32.store8 (i32.add (local.get $q_row) (local.get $j)) (local.get $q))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $qloop (i32.lt_u (local.get $j) (global.get $D_MID)))
      )

      (local.set $t (i32.add (local.get $t) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $tloop (i32.lt_u (local.get $t) (global.get $T)))
    )
  )

  ;; Unpack one base-3 TQ1_0 row (64 bytes -> 320 trits) into {0,1} pos/neg indicator arrays
  (func $unpack_base3_row (param $row_ptr i32)
    (local $b i32)
    (local $code i32)
    (local $lut i32)
    (local $dst i32)
    (local $j i32)
    (local $trit i32)

    (local.set $b (i32.const 0))
    (loop $bloop
      (local.set $code (i32.load8_u (i32.add (local.get $row_ptr) (local.get $b))))
      (local.set $lut (i32.add (global.get $LUT_B3_OFF) (i32.shl (local.get $code) (i32.const 3))))
      (local.set $dst (i32.mul (local.get $b) (i32.const 5)))

      (local.set $j (i32.const 0))
      (loop $jloop
        (local.set $trit (i32.load8_s (i32.add (local.get $lut) (local.get $j))))
        (i32.store8 (i32.add (global.get $POS_IND_OFF) (i32.add (local.get $dst) (local.get $j)))
                    (i32.eq (local.get $trit) (i32.const 1)))
        (i32.store8 (i32.add (global.get $NEG_IND_OFF) (i32.add (local.get $dst) (local.get $j)))
                    (i32.eq (local.get $trit) (i32.const -1)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $jloop (i32.lt_u (local.get $j) (i32.const 5)))
      )

      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $bloop (i32.lt_u (local.get $b) (i32.const 64)))
    )
  )

  ;; Layer 2: Base-3 TQ1_0 ternary matmul + residual connection
  ;; Computes Y_out[T x D_OUT] = H_q8[T x D_MID] @ W_down_b3[D_OUT x D_MID]^T + X_raw[T x D_OUT]
  ;; Uses i32x4.relaxed_dot_i8x16_i7x16_add_s with {0,1} indicators (strictly in [0,127] => bit-exact!).
  (func $bitnet_matmul_base3
    (local $n i32)
    (local $t i32)
    (local $k i32)
    (local $h_row i32)
    (local $acc_pos v128)
    (local $acc_neg v128)
    (local $h_vec v128)
    (local $diff v128)
    (local $dot i32)
    (local $res i32)
    (local $out_idx i32)

    ;; Outer loop over output neurons n so each base-3 weight row is unpacked once for all T tokens
    (local.set $n (i32.const 0))
    (loop $nloop
      (call $unpack_base3_row (i32.add (global.get $W_DN_OFF) (i32.shl (local.get $n) (i32.const 6))))

      (local.set $t (i32.const 0))
      (loop $tloop
        (local.set $h_row (i32.add (global.get $H_Q8_OFF) (i32.mul (local.get $t) (global.get $D_MID))))
        (local.set $acc_pos (v128.const i32x4 0 0 0 0))
        (local.set $acc_neg (v128.const i32x4 0 0 0 0))

        (local.set $k (i32.const 0))
        (loop $kloop
          (local.set $h_vec (v128.load (i32.add (local.get $h_row) (local.get $k))))
          (local.set $acc_pos
            (i32x4.relaxed_dot_i8x16_i7x16_add_s
              (local.get $h_vec)
              (v128.load (i32.add (global.get $POS_IND_OFF) (local.get $k)))
              (local.get $acc_pos)))
          (local.set $acc_neg
            (i32x4.relaxed_dot_i8x16_i7x16_add_s
              (local.get $h_vec)
              (v128.load (i32.add (global.get $NEG_IND_OFF) (local.get $k)))
              (local.get $acc_neg)))
          (local.set $k (i32.add (local.get $k) (i32.const 16)))
          (@metadata.code.branch_hint "\01")
          (br_if $kloop (i32.lt_u (local.get $k) (global.get $D_MID)))
        )

        (local.set $diff (i32x4.sub (local.get $acc_pos) (local.get $acc_neg)))
        (local.set $dot
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $diff)) (i32x4.extract_lane 1 (local.get $diff)))
            (i32.add (i32x4.extract_lane 2 (local.get $diff)) (i32x4.extract_lane 3 (local.get $diff)))))

        ;; Add residual X_raw[t, n]
        (local.set $out_idx (i32.add (i32.mul (local.get $t) (global.get $D_OUT)) (local.get $n)))
        (local.set $res (i32.load16_s (i32.add (global.get $X_RAW_OFF) (i32.shl (local.get $out_idx) (i32.const 1)))))
        (i32.store
          (i32.add (global.get $Y_OUT_OFF) (i32.shl (local.get $out_idx) (i32.const 2)))
          (i32.add (local.get $dot) (local.get $res)))

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $tloop (i32.lt_u (local.get $t) (global.get $T)))
      )

      (local.set $n (i32.add (local.get $n) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $nloop (i32.lt_u (local.get $n) (global.get $D_OUT)))
    )
  )

  ;; 64-bit FNV-1a checksum over Y_out[24 x 256] and quantization scales
  (func $checksum_outputs (result i64)
    (local $h i64)
    (local $i i32)
    (local $n i32)
    (local $v i64)

    (local.set $h (i64.const 14695981039346656037))
    (local.set $n (i32.mul (global.get $T) (global.get $D_OUT)))
    (local.set $i (i32.const 0))
    (loop $yloop
      (local.set $v (i64.extend_i32_u (i32.load (i32.add (global.get $Y_OUT_OFF) (i32.shl (local.get $i) (i32.const 2))))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $yloop (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; Mix per-token activation quantization scales
    (local.set $i (i32.const 0))
    (loop $sloop
      (local.set $v (i64.extend_i32_u (i32.load (i32.add (global.get $X_SCALE_OFF) (i32.shl (local.get $i) (i32.const 2))))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211)))
      (local.set $v (i64.extend_i32_u (i32.load (i32.add (global.get $H_SCALE_OFF) (i32.shl (local.get $i) (i32.const 2))))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $sloop (i32.lt_u (local.get $i) (global.get $T)))
    )

    (local.get $h)
  )

  ;; Pure, idempotent benchmark entry point
  (func (export "benchmark") (result i64)
    (call $init_base3_lut)
    (call $init_tensors)
    (call $absmax_quantize_i16_to_i8
      (global.get $X_RAW_OFF)
      (global.get $X_Q8_OFF)
      (global.get $X_SCALE_OFF)
      (global.get $T)
      (global.get $D_IN))
    (call $bitnet_matmul_2bit)
    (call $relu2_and_requantize)
    (call $bitnet_matmul_base3)
    (call $checksum_outputs)
  )
)

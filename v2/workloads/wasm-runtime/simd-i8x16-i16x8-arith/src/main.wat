(module
  ;; ============================================================================
  ;; Packed 8-bit/16-bit SIMD128 Image Morphology, Sobel & Tone Pipeline (Wasm 2.0)
  ;; Exercises EVERY i8x16 and i16x8 SIMD128 instruction in Wasm 2.0:
  ;;   i8x16: splat, extract_lane_s/u, replace_lane, shuffle, swizzle,
  ;;          eq, ne, lt_s/u, gt_s/u, le_s/u, ge_s/u,
  ;;          abs, neg, popcnt, all_true, bitmask,
  ;;          narrow_i16x8_s/u, shl, shr_s/u,
  ;;          add, add_sat_s/u, sub, sub_sat_s/u,
  ;;          min_s/u, max_s/u, avgr_u
  ;;   i16x8: splat, extract_lane_s/u, replace_lane,
  ;;          eq, ne, lt_s/u, gt_s/u, le_s/u, ge_s/u,
  ;;          abs, neg, all_true, bitmask,
  ;;          narrow_i32x4_s/u, extend_low/high_i8x16_s/u,
  ;;          shl, shr_s/u, add, add_sat_s/u, sub, sub_sat_s/u, mul,
  ;;          min_s/u, max_s/u, avgr_u, q15mulr_sat_s,
  ;;          extmul_low/high_i8x16_s/u, extadd_pairwise_i8x16_s/u
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  ;; 1 page (64 KiB) linear memory:
  ;;   0x0000..0x0040 : Tone-curve LUT, Sobel weights & Q15 gains
  ;;   0x0400..0x2400 : 128x64 8-bit primary image frame (8192 B)
  ;;   0x2400..0x4400 : 128x64 8-bit reference frame (8192 B)
  ;;   0x4400..0x6400 : 16-bit gradient / HDR frame A (4096 i16 = 8192 B)
  ;;   0x6400..0x8400 : 16-bit gradient / HDR frame B (4096 i16 = 8192 B)
  ;;   0x8400..0xA400 : 128x64 8-bit filtered output frame (8192 B)
  (memory $mem 1)

  ;; ----------------------------------------------------------------------------
  ;; FNV-1a 32-bit hash mixer
  ;; ----------------------------------------------------------------------------
  (func $fnv1a (param $h i32) (param $v i32) (result i32)
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (local.get $v) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 8)) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 16)) (i32.const 255))) (i32.const 16777619)))
    (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 24)) (i32.const 255))) (i32.const 16777619))
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministically initialize LUTs and 128x64 synthetic test image frames
  ;; ----------------------------------------------------------------------------
  (func $init_image
    (local $y i32)
    (local $x i32)
    (local $off i32)
    (local $rng i32)
    (local $row_v v128)
    (local $ref_v v128)

    ;; 0x0000: 16-entry S-curve nibble LUT for i8x16.swizzle
    (v128.store (i32.const 0)
      (v128.const i8x16 0 1 2 4 6 8 10 11 12 13 13 14 14 15 15 15))
    ;; 0x0010: Signed Sobel / directional weights (16 bytes)
    (v128.store (i32.const 16)
      (v128.const i8x16 -3 -2 -1 1 2 3 -4 4 -3 -1 1 3 -2 2 -5 5))
    ;; 0x0020: Unsigned sharpening weights (16 bytes)
    (v128.store (i32.const 32)
      (v128.const i8x16 3 5 7 9 11 13 15 17 19 17 15 13 11 9 7 5))
    ;; 0x0030: Q15 contrast enhancement weights (8 x i16)
    (v128.store (i32.const 48)
      (v128.const i16x8 24576 28672 -16384 20480 -24576 30720 -12288 26624))

    (local.set $rng (i32.const 0x517CC1B7))
    (local.set $y (i32.const 0))
    (loop $init_y
      (local.set $x (i32.const 0))
      (loop $init_x
        (local.set $off (i32.add (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))

        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

        ;; Synthesize structured gradient + checkerboard + dither texture
        (local.set $row_v
          (i8x16.add
            (i8x16.add
              (i8x16.splat (i32.add (i32.mul (local.get $y) (i32.const 3)) (local.get $x)))
              (v128.const i8x16 0 7 15 23 31 39 47 55 63 71 79 87 95 103 111 119)
            )
            (v128.and (i32x4.splat (local.get $rng)) (v128.const i8x16 31 31 31 31 31 31 31 31 31 31 31 31 31 31 31 31))
          )
        )
        (local.set $ref_v
          (i8x16.sub
            (local.get $row_v)
            (i8x16.splat (i32.xor (local.get $y) (local.get $x)))
          )
        )

        (v128.store (i32.add (i32.const 0x0400) (local.get $off)) (local.get $row_v))
        (v128.store (i32.add (i32.const 0x2400) (local.get $off)) (local.get $ref_v))
        (v128.store (i32.add (i32.const 0x4400) (local.get $off)) (v128.const i32x4 0 0 0 0))
        (v128.store (i32.add (i32.const 0x6400) (local.get $off)) (v128.const i32x4 0 0 0 0))
        (v128.store (i32.add (i32.const 0x8400) (local.get $off)) (v128.const i32x4 0 0 0 0))

        (local.set $x (i32.add (local.get $x) (i32.const 16)))
        (br_if $init_x (i32.lt_u (local.get $x) (i32.const 128)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $init_y (i32.lt_u (local.get $y) (i32.const 64)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 1: i8x16 Morphology, Tone-Curve Swizzle, Saturation & All-10 Cmp
  ;; Exercises EVERY i8x16 opcode (except narrow_i16x8_s/u, covered in Stage 2).
  ;; ----------------------------------------------------------------------------
  (func $stage_i8x16_morph_lut (param $pass i32) (result i32)
    (local $y i32)
    (local $x i32)
    (local $off i32)
    (local $dn_off i32)
    (local $lut v128)
    (local $p0 v128)
    (local $p1 v128)
    (local $pd v128)
    (local $ref v128)
    (local $pr v128)
    (local $dil_u v128)
    (local $ero_u v128)
    (local $grad_s v128)
    (local $tone v128)
    (local $sat v128)
    (local $m0 v128)
    (local $m1 v128)
    (local $m2 v128)
    (local $m3 v128)
    (local $m4 v128)
    (local $m5 v128)
    (local $m6 v128)
    (local $m7 v128)
    (local $m8 v128)
    (local $m9 v128)
    (local $pc v128)
    (local $ls i32)
    (local $lu i32)
    (local $acc i32)

    (local.set $lut (v128.load (i32.const 0)))
    (local.set $acc (i32.const 0))

    (local.set $y (i32.const 0))
    (loop $y_loop
      (local.set $x (i32.const 0))
      (loop $x_loop
        (local.set $off (i32.add (i32.shl (local.get $y) (i32.const 7)) (local.get $x)))
        (local.set $dn_off
          (i32.add
            (i32.shl (i32.and (i32.add (local.get $y) (i32.const 1)) (i32.const 63)) (i32.const 7))
            (local.get $x)
          )
        )

        (local.set $p0 (v128.load (i32.add (i32.const 0x0400) (local.get $off))))
        (local.set $p1 (v128.load (i32.add (i32.const 0x0400) (i32.and (i32.add (local.get $off) (i32.const 16)) (i32.const 8191)))))
        (local.set $pd (v128.load (i32.add (i32.const 0x0400) (local.get $dn_off))))
        (local.set $ref (v128.load (i32.add (i32.const 0x2400) (local.get $off))))

        ;; Right-shifted neighbor window via i8x16.shuffle
        (local.set $pr (i8x16.shuffle 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 (local.get $p0) (local.get $p1)))

        ;; Morphological dilation & erosion (unsigned + signed min/max) + avgr_u
        (local.set $dil_u (i8x16.max_u (i8x16.max_u (local.get $p0) (local.get $pr)) (local.get $pd)))
        (local.set $ero_u (i8x16.min_u (i8x16.min_u (local.get $p0) (local.get $pr)) (local.get $pd)))
        (local.set $grad_s
          (i8x16.sub_sat_s
            (i8x16.max_s (local.get $p0) (local.get $ref))
            (i8x16.min_s (local.get $pr) (local.get $pd))
          )
        )

        ;; Nibble-wise tone-curve substitution via i8x16.swizzle + shifts (shl, shr_u, shr_s)
        (local.set $tone
          (v128.or
            (i8x16.swizzle (local.get $lut) (v128.and (local.get $p0) (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15)))
            (i8x16.shl (i8x16.swizzle (local.get $lut) (i8x16.shr_u (local.get $p0) (i32.const 4))) (i32.const 4))
          )
        )

        ;; Saturating & wrapping 8-bit arithmetic: add, sub, add_sat_s/u, sub_sat_s/u, abs, neg, avgr_u
        (local.set $sat
          (i8x16.avgr_u
            (i8x16.add_sat_u (local.get $tone) (i8x16.sub_sat_u (local.get $dil_u) (local.get $ero_u)))
            (i8x16.add
              (i8x16.add_sat_s (i8x16.abs (local.get $grad_s)) (i8x16.shr_s (local.get $grad_s) (i32.const 2)))
              (i8x16.sub (i8x16.neg (local.get $ref)) (i8x16.splat (local.get $pass)))
            )
          )
        )

        ;; Exercise i8x16.extract_lane_s, i8x16.extract_lane_u, i8x16.replace_lane
        (local.set $ls (i8x16.extract_lane_s 3 (local.get $grad_s)))
        (local.set $lu (i8x16.extract_lane_u 12 (local.get $sat)))
        (local.set $sat (i8x16.replace_lane 0 (local.get $sat) (i32.add (local.get $ls) (local.get $lu))))

        ;; Exercise ALL 10 i8x16 comparison opcodes
        (local.set $m0 (i8x16.eq (local.get $p0) (local.get $ref)))
        (local.set $m1 (i8x16.ne (local.get $sat) (local.get $p0)))
        (local.set $m2 (i8x16.lt_s (local.get $grad_s) (local.get $ref)))
        (local.set $m3 (i8x16.lt_u (local.get $p0) (local.get $dil_u)))
        (local.set $m4 (i8x16.gt_s (local.get $sat) (local.get $grad_s)))
        (local.set $m5 (i8x16.gt_u (local.get $tone) (local.get $ero_u)))
        (local.set $m6 (i8x16.le_s (local.get $grad_s) (local.get $p0)))
        (local.set $m7 (i8x16.le_u (local.get $ero_u) (local.get $sat)))
        (local.set $m8 (i8x16.ge_s (local.get $ref) (local.get $grad_s)))
        (local.set $m9 (i8x16.ge_u (local.get $dil_u) (local.get $tone)))

        ;; Blend morphological edge mask using comparison masks
        (local.set $sat
          (v128.bitselect
            (local.get $sat)
            (i8x16.avgr_u (local.get $p0) (local.get $ref))
            (v128.or (v128.and (local.get $m3) (local.get $m5)) (v128.and (local.get $m4) (local.get $m9)))
          )
        )

        ;; Bit-density texture descriptor via i8x16.popcnt
        (local.set $pc (i8x16.popcnt (local.get $sat)))

        ;; Store updated primary frame and reference frame
        (v128.store (i32.add (i32.const 0x8400) (local.get $off)) (local.get $sat))
        (v128.store (i32.add (i32.const 0x2400) (local.get $off)) (i8x16.avgr_u (local.get $ref) (local.get $sat)))

        ;; Fold all_true, bitmask, and popcnt lane into accumulator
        (local.set $acc
          (i32.add
            (i32.rotl (local.get $acc) (i32.const 3))
            (i32.xor
              (i32.add
                (i8x16.all_true (local.get $sat))
                (i8x16.bitmask (v128.xor (local.get $m0) (v128.xor (local.get $m1) (local.get $m2))))
              )
              (i32.add
                (i8x16.bitmask (v128.xor (local.get $m6) (v128.xor (local.get $m7) (local.get $m8))))
                (i8x16.extract_lane_u 7 (local.get $pc))
              )
            )
          )
        )

        (local.set $x (i32.add (local.get $x) (i32.const 16)))
        (br_if $x_loop (i32.lt_u (local.get $x) (i32.const 128)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $y_loop (i32.lt_u (local.get $y) (i32.const 64)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 2: i16x8 Widening Sobel/HDR Filter, All-10 Cmp, Q15 & Narrowing Pack
  ;; Exercises EVERY i16x8 opcode + i8x16.narrow_i16x8_s/u.
  ;; ----------------------------------------------------------------------------
  (func $stage_i16x8_sobel_hdr (param $pass i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $px v128)
    (local $rf v128)
    (local $ws v128)
    (local $wu v128)
    (local $q15w v128)
    (local $lo_s v128)
    (local $hi_s v128)
    (local $lo_u v128)
    (local $hi_u v128)
    (local $em_s v128)
    (local $em_u v128)
    (local $pw v128)
    (local $g0 v128)
    (local $g1 v128)
    (local $hdr v128)
    (local $n16_s v128)
    (local $n16_u v128)
    (local $pack_s v128)
    (local $pack_u v128)
    (local $c0 v128)
    (local $c1 v128)
    (local $c2 v128)
    (local $c3 v128)
    (local $c4 v128)
    (local $c5 v128)
    (local $c6 v128)
    (local $c7 v128)
    (local $c8 v128)
    (local $c9 v128)
    (local $e_s i32)
    (local $e_u i32)
    (local $acc i32)

    (local.set $ws (v128.load (i32.const 16)))
    (local.set $wu (v128.load (i32.const 32)))
    (local.set $q15w (v128.load (i32.const 48)))
    (local.set $acc (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $tile_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))
      (local.set $px (v128.load (i32.add (i32.const 0x8400) (local.get $off))))
      (local.set $rf (v128.load (i32.add (i32.const 0x2400) (local.get $off))))

      ;; All 4 i16x8.extend_{low,high}_i8x16_{s,u}
      (local.set $lo_s (i16x8.extend_low_i8x16_s (local.get $px)))
      (local.set $hi_s (i16x8.extend_high_i8x16_s (local.get $px)))
      (local.set $lo_u (i16x8.extend_low_i8x16_u (local.get $rf)))
      (local.set $hi_u (i16x8.extend_high_i8x16_u (local.get $rf)))

      ;; All 4 i16x8.extmul_{low,high}_i8x16_{s,u}
      (local.set $em_s
        (i16x8.add_sat_s
          (i16x8.extmul_low_i8x16_s (local.get $px) (local.get $ws))
          (i16x8.extmul_high_i8x16_s (local.get $px) (local.get $ws))
        )
      )
      (local.set $em_u
        (i16x8.sub_sat_u
          (i16x8.extmul_low_i8x16_u (local.get $px) (local.get $wu))
          (i16x8.shr_u (i16x8.extmul_high_i8x16_u (local.get $rf) (local.get $wu)) (i32.const 1))
        )
      )

      ;; Both i16x8.extadd_pairwise_i8x16_s and i16x8.extadd_pairwise_i8x16_u
      (local.set $pw
        (i16x8.add
          (i16x8.extadd_pairwise_i8x16_s (local.get $px))
          (i16x8.extadd_pairwise_i8x16_u (local.get $rf))
        )
      )

      ;; 16-bit Sobel gradient & HDR contrast shaping:
      ;; add, sub, add_sat_s/u, sub_sat_s/u, mul, abs, neg, shl, shr_s/u,
      ;; min_s/u, max_s/u, avgr_u, q15mulr_sat_s
      (local.set $g0
        (i16x8.add_sat_s
          (i16x8.sub_sat_s (i16x8.shl (local.get $lo_s) (i32.const 2)) (local.get $hi_s))
          (i16x8.mul (i16x8.shr_s (local.get $em_s) (i32.const 2)) (i16x8.splat (i32.add (local.get $pass) (i32.const 3))))
        )
      )
      (local.set $g1
        (i16x8.add_sat_u
          (i16x8.avgr_u (local.get $lo_u) (local.get $hi_u))
          (i16x8.shr_u (local.get $em_u) (i32.const 3))
        )
      )
      (local.set $hdr
        (i16x8.sub
          (i16x8.q15mulr_sat_s (i16x8.max_s (i16x8.min_s (local.get $g0) (local.get $pw)) (i16x8.neg (local.get $em_s))) (local.get $q15w))
          (i16x8.min_u (i16x8.max_u (local.get $g1) (i16x8.abs (local.get $g0))) (v128.const i16x8 4095 4095 4095 4095 4095 4095 4095 4095))
        )
      )

      ;; Exercise i16x8.extract_lane_s, i16x8.extract_lane_u, i16x8.replace_lane
      (local.set $e_s (i16x8.extract_lane_s 2 (local.get $hdr)))
      (local.set $e_u (i16x8.extract_lane_u 5 (local.get $g1)))
      (local.set $hdr (i16x8.replace_lane 0 (local.get $hdr) (i32.xor (local.get $e_s) (local.get $e_u))))

      ;; Exercise ALL 10 i16x8 comparison opcodes
      (local.set $c0 (i16x8.eq (local.get $g0) (local.get $g1)))
      (local.set $c1 (i16x8.ne (local.get $hdr) (local.get $pw)))
      (local.set $c2 (i16x8.lt_s (local.get $g0) (local.get $em_s)))
      (local.set $c3 (i16x8.lt_u (local.get $g1) (local.get $em_u)))
      (local.set $c4 (i16x8.gt_s (local.get $hdr) (local.get $lo_s)))
      (local.set $c5 (i16x8.gt_u (local.get $em_u) (local.get $hi_u)))
      (local.set $c6 (i16x8.le_s (local.get $pw) (local.get $g0)))
      (local.set $c7 (i16x8.le_u (local.get $lo_u) (local.get $g1)))
      (local.set $c8 (i16x8.ge_s (local.get $hdr) (local.get $hi_s)))
      (local.set $c9 (i16x8.ge_u (local.get $g1) (local.get $pw)))

      ;; Exercise both i16x8.narrow_i32x4_s and i16x8.narrow_i32x4_u via 32-bit dot/pairwise energy
      (local.set $n16_s
        (i16x8.narrow_i32x4_s
          (i32x4.dot_i16x8_s (local.get $g0) (local.get $pw))
          (i32x4.extadd_pairwise_i16x8_s (local.get $hdr))
        )
      )
      (local.set $n16_u
        (i16x8.narrow_i32x4_u
          (i32x4.extadd_pairwise_i16x8_u (local.get $g1))
          (i32x4.extadd_pairwise_i16x8_u (local.get $em_u))
        )
      )

      ;; Store 16-bit HDR frames A and B
      (v128.store (i32.add (i32.const 0x4400) (local.get $off)) (i16x8.add_sat_s (local.get $hdr) (local.get $n16_s)))
      (v128.store (i32.add (i32.const 0x6400) (local.get $off)) (i16x8.avgr_u (local.get $g1) (local.get $n16_u)))

      ;; Narrow 16-bit results back to 8-bit using BOTH i8x16.narrow_i16x8_s and i8x16.narrow_i16x8_u
      (local.set $pack_s (i8x16.narrow_i16x8_s (local.get $hdr) (local.get $n16_s)))
      (local.set $pack_u (i8x16.narrow_i16x8_u (local.get $g1) (local.get $n16_u)))

      ;; Feed narrowed 8-bit frame back into primary image (0x0400) for next pass
      (v128.store (i32.add (i32.const 0x0400) (local.get $off))
        (i8x16.avgr_u (v128.xor (local.get $pack_s) (local.get $px)) (local.get $pack_u))
      )

      ;; Exercise i16x8.all_true and i16x8.bitmask across all comparison results
      (local.set $acc
        (i32.add
          (i32.rotl (local.get $acc) (i32.const 5))
          (i32.xor
            (i32.add
              (i16x8.all_true (local.get $hdr))
              (i32.shl (i16x8.bitmask (v128.xor (local.get $c0) (v128.xor (local.get $c1) (local.get $c2)))) (i32.const 1))
            )
            (i32.add
              (i32.shl (i16x8.bitmask (v128.xor (local.get $c3) (v128.xor (local.get $c4) (local.get $c5)))) (i32.const 9))
              (i32.shl (i16x8.bitmask (v128.xor (local.get $c6) (v128.xor (local.get $c7) (v128.xor (local.get $c8) (local.get $c9))))) (i32.const 17))
            )
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $tile_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: 12 coupled 8/16-bit image passes + checksum
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i32)
    (local $pass i32)
    (local $hash i32)
    (local $ptr i32)

    (call $init_image)
    (local.set $hash (i32.const 2166136261))

    (local.set $pass (i32.const 0))
    (loop $passes
      (local.set $hash (call $fnv1a (local.get $hash) (call $stage_i8x16_morph_lut (local.get $pass))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $stage_i16x8_sobel_hdr (local.get $pass))))

      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $passes (i32.lt_u (local.get $pass) (i32.const 12)))
    )

    ;; Fold 16-bit HDR frames A/B and final 8-bit output frame (0x4400..0xA400)
    (local.set $ptr (i32.const 0x4400))
    (loop $hash_out
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_out (i32.lt_u (local.get $ptr) (i32.const 0xA400)))
    )

    (local.get $hash)
  )
)

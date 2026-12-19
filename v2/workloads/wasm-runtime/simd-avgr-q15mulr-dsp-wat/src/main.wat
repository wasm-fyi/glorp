(module
  ;; ============================================================================
  ;; Fixed-Point SIMD128 Audio & Video DSP Kernel (Wasm 2.0)
  ;; Combines:
  ;;   - i16x8.q15mulr_sat_s  (Q15 fixed-point FIR filter bank & M/S matrixing)
  ;;   - i32x4.dot_i16x8_s    (windowed autocorrelation & matched-filter energy)
  ;;   - i8x16.avgr_u         (8-bit half-pel/quarter-pel motion bi-prediction)
  ;;   - i16x8.avgr_u         (16-bit HDR temporal bi-prediction & denoising)
  ;;   - All 4 extadd_pairwise ops:
  ;;       i16x8.extadd_pairwise_i8x16_s, i16x8.extadd_pairwise_i8x16_u,
  ;;       i32x4.extadd_pairwise_i16x8_s, i32x4.extadd_pairwise_i16x8_u
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  ;; 1 page (64 KiB) linear memory:
  ;;   0x0000..0x0080 : 4-band Q15 FIR coefficient sets (4 x 16 i16 taps)
  ;;   0x0080..0x0100 : Q15 envelope & stereo crossfeed weights
  ;;   0x0400..0x1400 : Q15 audio channel L (2048 i16 samples = 4096 B)
  ;;   0x1400..0x2400 : Q15 audio channel R (2048 i16 samples = 4096 B)
  ;;   0x2400..0x3400 : Filtered audio output L (4096 B)
  ;;   0x3400..0x4400 : Filtered audio output R (4096 B)
  ;;   0x4400..0x5400 : 8-bit luma reference frame A (64x64 = 4096 B)
  ;;   0x5400..0x6400 : 8-bit luma reference frame B (64x64 = 4096 B)
  ;;   0x6400..0x7400 : 8-bit motion-compensated output frame (4096 B)
  ;;   0x7400..0x8400 : 16-bit HDR reference frame A (2048 u16 = 4096 B)
  ;;   0x8400..0x9400 : 16-bit HDR reference frame B (2048 u16 = 4096 B)
  ;;   0x9400..0xA400 : 16-bit HDR denoised output frame (4096 B)
  ;;   0xA400..0xAC00 : Sub-band dot-product & energy accumulators (512 i32)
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
  ;; Initialize Q15 filter coefficients, audio signals, and 8/16-bit video frames
  ;; Every byte used by the benchmark is deterministically overwritten.
  ;; ----------------------------------------------------------------------------
  (func $init_buffers
    (local $i i32)
    (local $rng i32)
    (local $s1 i32)
    (local $s2 i32)
    (local $va v128)
    (local $vb v128)

    ;; Band 0: Low-pass Q15 symmetric FIR (16 taps)
    (v128.store (i32.const 0)
      (v128.const i16x8 412 1024 2140 3890 5620 7110 8020 8192))
    (v128.store (i32.const 16)
      (v128.const i16x8 8192 8020 7110 5620 3890 2140 1024 412))

    ;; Band 1: Band-pass Q15 FIR (16 taps)
    (v128.store (i32.const 32)
      (v128.const i16x8 -980 -2150 1420 5840 7680 3120 -4210 -7940))
    (v128.store (i32.const 48)
      (v128.const i16x8 -7940 -4210 3120 7680 5840 1420 -2150 -980))

    ;; Band 2: High-pass Q15 FIR (16 taps)
    (v128.store (i32.const 64)
      (v128.const i16x8 512 -1450 2890 -4910 6820 -8940 11200 -14336))
    (v128.store (i32.const 80)
      (v128.const i16x8 14336 -11200 8940 -6820 4910 -2890 1450 -512))

    ;; Band 3: Notch / emphasis Q15 FIR (16 taps, includes -32768 edge case for q15mulr_sat_s)
    (v128.store (i32.const 96)
      (v128.const i16x8 -32768 16384 -8192 12288 -24576 28672 -16384 32767))
    (v128.store (i32.const 112)
      (v128.const i16x8 32767 -16384 28672 -24576 12288 -8192 16384 -32768))

    ;; Q15 envelope & stereo crossfeed matrices (0x0080..0x0100)
    (v128.store (i32.const 128) (v128.const i16x8 23170 23170 23170 23170 23170 23170 23170 23170))
    (v128.store (i32.const 144) (v128.const i16x8 11585 -11585 11585 -11585 11585 -11585 11585 -11585))
    (v128.store (i32.const 160) (v128.const i16x8 29491 27852 26214 24576 22937 21299 19660 18022))
    (v128.store (i32.const 176) (v128.const i16x8 -32768 -24576 -16384 -8192 8192 16384 24576 32767))

    ;; Synthesize 2048 stereo Q15 audio samples (L @ 0x0400, R @ 0x1400)
    (local.set $rng (i32.const 0x6D2B79F5))
    (local.set $i (i32.const 0))
    (loop $audio_init
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $s1
        (i32.add
          (i32.sub (i32.shl (i32.and (i32.mul (local.get $i) (i32.const 37)) (i32.const 255)) (i32.const 7)) (i32.const 16384))
          (i32.shr_s (local.get $rng) (i32.const 19))
        )
      )
      (local.set $s2
        (i32.sub
          (i32.sub (i32.shl (i32.and (i32.mul (local.get $i) (i32.const 53)) (i32.const 255)) (i32.const 7)) (i32.const 16384))
          (i32.shr_s (i32.rotl (local.get $rng) (i32.const 9)) (i32.const 19))
        )
      )

      ;; Periodically inject Q15 extremes (-32768 / 32767) to stress q15mulr_sat_s saturation
      (if (i32.eqz (i32.and (local.get $i) (i32.const 63)))
        (then
          (local.set $s1 (i32.const -32768))
          (local.set $s2 (i32.const 32767))
        )
      )

      (i32.store16 (i32.add (i32.const 0x0400) (i32.shl (local.get $i) (i32.const 1))) (local.get $s1))
      (i32.store16 (i32.add (i32.const 0x1400) (i32.shl (local.get $i) (i32.const 1))) (local.get $s2))
      (i32.store16 (i32.add (i32.const 0x2400) (i32.shl (local.get $i) (i32.const 1))) (i32.const 0))
      (i32.store16 (i32.add (i32.const 0x3400) (i32.shl (local.get $i) (i32.const 1))) (i32.const 0))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $audio_init (i32.lt_u (local.get $i) (i32.const 2048)))
    )

    ;; Synthesize 8-bit 64x64 luma frames A/B and 16-bit HDR frames A/B
    (local.set $i (i32.const 0))
    (loop $frame_init
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $va
        (i8x16.add
          (i32x4.splat (local.get $rng))
          (v128.const i8x16 0 17 34 51 68 85 102 119 136 153 170 187 204 221 238 255)
        )
      )
      (local.set $vb
        (i8x16.sub
          (i32x4.splat (i32.rotl (local.get $rng) (i32.const 11)))
          (i8x16.splat (i32.shr_u (local.get $i) (i32.const 4)))
        )
      )

      (v128.store (i32.add (i32.const 0x4400) (local.get $i)) (local.get $va))
      (v128.store (i32.add (i32.const 0x5400) (local.get $i)) (local.get $vb))
      (v128.store (i32.add (i32.const 0x6400) (local.get $i)) (v128.const i32x4 0 0 0 0))

      ;; 16-bit HDR frames (full 0..65535 unsigned range)
      (v128.store (i32.add (i32.const 0x7400) (local.get $i))
        (i16x8.add (local.get $va) (v128.const i16x8 0x1000 0x3000 0x5000 0x7000 0x9000 0xB000 0xD000 0xF000))
      )
      (v128.store (i32.add (i32.const 0x8400) (local.get $i))
        (i16x8.sub (local.get $vb) (i16x8.splat (i32.mul (local.get $i) (i32.const 17))))
      )
      (v128.store (i32.add (i32.const 0x9400) (local.get $i)) (v128.const i32x4 0 0 0 0))

      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $frame_init (i32.lt_u (local.get $i) (i32.const 4096)))
    )

    ;; Zero accumulator buffer (0xA400..0xAC00)
    (local.set $i (i32.const 0))
    (loop $acc_zero
      (v128.store (i32.add (i32.const 0xA400) (local.get $i)) (v128.const i32x4 0 0 0 0))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $acc_zero (i32.lt_u (local.get $i) (i32.const 2048)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 1: Q15 Multi-Band Polyphase FIR Filter & Stereo M/S Matrix
  ;; Heavily exercises i16x8.q15mulr_sat_s, i16x8.add_sat_s, i16x8.sub_sat_s,
  ;; and sliding-window shuffles over 2048 stereo Q15 audio samples.
  ;; ----------------------------------------------------------------------------
  (func $q15_fir_bandpass (param $pass i32) (result i32)
    (local $band_off i32)
    (local $c0 v128)
    (local $c1 v128)
    (local $env v128)
    (local $xfd v128)
    (local $off i32)
    (local $l0 v128)
    (local $l1 v128)
    (local $r0 v128)
    (local $r1 v128)
    (local $ls v128)
    (local $rs v128)
    (local $out_l v128)
    (local $out_r v128)
    (local $mid v128)
    (local $side v128)
    (local $acc_pair v128)
    (local $energy i32)

    ;; Select one of 4 filter bands based on pass index
    (local.set $band_off (i32.shl (i32.and (local.get $pass) (i32.const 3)) (i32.const 5)))
    (local.set $c0 (v128.load (local.get $band_off)))
    (local.set $c1 (v128.load offset=16 (local.get $band_off)))
    (local.set $env (v128.load (i32.const 128)))
    (local.set $xfd (v128.load (i32.const 144)))

    (local.set $energy (i32.const 0))
    (local.set $off (i32.const 0))
    (loop $fir_loop
      ;; Load current and next 8-sample Q15 vectors (wrap at 4096 bytes)
      (local.set $l0 (v128.load (i32.add (i32.const 0x0400) (local.get $off))))
      (local.set $l1 (v128.load (i32.add (i32.const 0x0400) (i32.and (i32.add (local.get $off) (i32.const 16)) (i32.const 4095)))))
      (local.set $r0 (v128.load (i32.add (i32.const 0x1400) (local.get $off))))
      (local.set $r1 (v128.load (i32.add (i32.const 0x1400) (i32.and (i32.add (local.get $off) (i32.const 16)) (i32.const 4095)))))

      ;; 1-sample and 3-sample shifted sliding windows via i8x16.shuffle
      (local.set $ls (i8x16.shuffle 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 (local.get $l0) (local.get $l1)))
      (local.set $rs (i8x16.shuffle 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 (local.get $r0) (local.get $r1)))

      ;; Polyphase Q15 FIR filtering using i16x8.q15mulr_sat_s
      (local.set $out_l
        (i16x8.add_sat_s
          (i16x8.q15mulr_sat_s (local.get $l0) (local.get $c0))
          (i16x8.q15mulr_sat_s (local.get $ls) (local.get $c1))
        )
      )
      (local.set $out_r
        (i16x8.add_sat_s
          (i16x8.q15mulr_sat_s (local.get $r0) (local.get $c0))
          (i16x8.q15mulr_sat_s (local.get $rs) (local.get $c1))
        )
      )

      ;; Mid/Side stereo matrixing + Q15 soft gain envelope
      (local.set $mid (i16x8.q15mulr_sat_s (i16x8.add_sat_s (local.get $out_l) (local.get $out_r)) (local.get $env)))
      (local.set $side (i16x8.q15mulr_sat_s (i16x8.sub_sat_s (local.get $out_l) (local.get $out_r)) (local.get $xfd)))

      ;; Reconstruct L/R outputs and blend with window weights
      (local.set $out_l (i16x8.q15mulr_sat_s (i16x8.add_sat_s (local.get $mid) (local.get $side)) (v128.load (i32.const 160))))
      (local.set $out_r (i16x8.q15mulr_sat_s (i16x8.sub_sat_s (local.get $mid) (local.get $side)) (v128.load (i32.const 176))))

      (v128.store (i32.add (i32.const 0x2400) (local.get $off)) (local.get $out_l))
      (v128.store (i32.add (i32.const 0x3400) (local.get $off)) (local.get $out_r))

      ;; Feed back filtered signal with saturation into input buffer for next pass
      (v128.store (i32.add (i32.const 0x0400) (local.get $off))
        (i16x8.add_sat_s (i16x8.q15mulr_sat_s (local.get $l0) (local.get $env)) (local.get $out_l))
      )
      (v128.store (i32.add (i32.const 0x1400) (local.get $off))
        (i16x8.sub_sat_s (i16x8.q15mulr_sat_s (local.get $r0) (local.get $env)) (local.get $out_r))
      )

      ;; Track signed pairwise decimated DC energy via i32x4.extadd_pairwise_i16x8_s
      (local.set $acc_pair
        (i32x4.add
          (i32x4.extadd_pairwise_i16x8_s (local.get $out_l))
          (i32x4.extadd_pairwise_i16x8_s (local.get $out_r))
        )
      )
      (local.set $energy
        (i32.add
          (local.get $energy)
          (i32.xor
            (i32.add (i32x4.extract_lane 0 (local.get $acc_pair)) (i32x4.extract_lane 1 (local.get $acc_pair)))
            (i32.add (i32x4.extract_lane 2 (local.get $acc_pair)) (i32x4.extract_lane 3 (local.get $acc_pair)))
          )
        )
      )

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $fir_loop (i32.lt_u (local.get $off) (i32.const 4096)))
    )

    (local.get $energy)
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 2: Windowed Autocorrelation & Cross-Band Matched Filter
  ;; Heavily exercises i32x4.dot_i16x8_s and i32x4.extadd_pairwise_i16x8_s
  ;; ----------------------------------------------------------------------------
  (func $dot_correlate_energy (param $pass i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $lag_off i32)
    (local $fl v128)
    (local $fr v128)
    (local $fl_lag v128)
    (local $fr_lag v128)
    (local $taps v128)
    (local $dot_auto v128)
    (local $dot_cross v128)
    (local $dot_match v128)
    (local $acc_addr i32)
    (local $prev v128)
    (local $comb v128)
    (local $total i32)

    (local.set $taps (v128.load (i32.shl (i32.and (local.get $pass) (i32.const 3)) (i32.const 5))))
    (local.set $total (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $corr_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))
      (local.set $lag_off (i32.and (i32.add (local.get $off) (i32.shl (i32.add (local.get $pass) (i32.const 1)) (i32.const 4))) (i32.const 4095)))

      (local.set $fl (v128.load (i32.add (i32.const 0x2400) (local.get $off))))
      (local.set $fr (v128.load (i32.add (i32.const 0x3400) (local.get $off))))
      (local.set $fl_lag (v128.load (i32.add (i32.const 0x2400) (local.get $lag_off))))
      (local.set $fr_lag (v128.load (i32.add (i32.const 0x3400) (local.get $lag_off))))

      ;; Autocorrelation, L/R cross-correlation, and matched filter dot products
      (local.set $dot_auto (i32x4.dot_i16x8_s (local.get $fl) (local.get $fl_lag)))
      (local.set $dot_cross (i32x4.dot_i16x8_s (local.get $fl) (local.get $fr_lag)))
      (local.set $dot_match (i32x4.dot_i16x8_s (i16x8.sub_sat_s (local.get $fl) (local.get $fr)) (local.get $taps)))

      (local.set $comb
        (i32x4.add
          (i32x4.sub (local.get $dot_auto) (local.get $dot_cross))
          (i32x4.add (local.get $dot_match) (i32x4.extadd_pairwise_i16x8_s (local.get $fr)))
        )
      )

      ;; Accumulate into 512-word (128 v128) energy table @ 0xA400
      (local.set $acc_addr (i32.add (i32.const 0xA400) (i32.and (local.get $off) (i32.const 2032))))
      (local.set $prev (v128.load (local.get $acc_addr)))
      (local.set $comb (i32x4.add (local.get $prev) (i32x4.shr_s (local.get $comb) (i32.const 4))))
      (v128.store (local.get $acc_addr) (local.get $comb))

      (local.set $total
        (i32.xor
          (local.get $total)
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $comb)) (i32x4.extract_lane 1 (local.get $comb)))
            (i32.add (i32x4.extract_lane 2 (local.get $comb)) (i32x4.extract_lane 3 (local.get $comb)))
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $corr_loop (i32.lt_u (local.get $i) (i32.const 256)))
    )

    (local.get $total)
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 3: 8-bit Half-Pel / Quarter-Pel Motion Bi-Prediction & Pairwise DC
  ;; Exercises i8x16.avgr_u, i16x8.extadd_pairwise_i8x16_u,
  ;; i16x8.extadd_pairwise_i8x16_s, i32x4.extadd_pairwise_i16x8_u,
  ;; i32x4.extadd_pairwise_i16x8_s.
  ;; ----------------------------------------------------------------------------
  (func $motion_avgr_8bit (param $pass i32) (result i32)
    (local $row i32)
    (local $col i32)
    (local $off i32)
    (local $next_row_off i32)
    (local $a0 v128)
    (local $a1 v128)
    (local $a_dn v128)
    (local $b0 v128)
    (local $hpel_h v128)
    (local $hpel_v v128)
    (local $qpel v128)
    (local $bipred v128)
    (local $res_s v128)
    (local $dc_u16 v128)
    (local $res_s16 v128)
    (local $dc_u32 v128)
    (local $res_s32 v128)
    (local $hash_acc i32)

    (local.set $hash_acc (i32.const 0))
    (local.set $row (i32.const 0))
    (loop $row_loop
      (local.set $col (i32.const 0))
      (loop $col_loop
        (local.set $off (i32.add (i32.shl (local.get $row) (i32.const 6)) (local.get $col)))
        (local.set $next_row_off (i32.add (i32.shl (i32.and (i32.add (local.get $row) (i32.const 1)) (i32.const 63)) (i32.const 6)) (local.get $col)))

        (local.set $a0 (v128.load (i32.add (i32.const 0x4400) (local.get $off))))
        (local.set $a1 (v128.load (i32.add (i32.const 0x4400) (i32.and (i32.add (local.get $off) (i32.const 1)) (i32.const 4079)))))
        (local.set $a_dn (v128.load (i32.add (i32.const 0x4400) (local.get $next_row_off))))
        (local.set $b0 (v128.load (i32.add (i32.const 0x5400) (local.get $off))))

        ;; Horizontal half-pel, vertical half-pel, diagonal quarter-pel, and bi-prediction
        (local.set $hpel_h (i8x16.avgr_u (local.get $a0) (local.get $a1)))
        (local.set $hpel_v (i8x16.avgr_u (local.get $a0) (local.get $a_dn)))
        (local.set $qpel (i8x16.avgr_u (local.get $hpel_h) (local.get $hpel_v)))
        (local.set $bipred (i8x16.avgr_u (local.get $qpel) (local.get $b0)))

        (v128.store (i32.add (i32.const 0x6400) (local.get $off)) (local.get $bipred))

        ;; Update reference frames alternately for multi-pass temporal diffusion
        (v128.store (i32.add (i32.const 0x4400) (local.get $off)) (i8x16.avgr_u (local.get $a0) (local.get $bipred)))
        (v128.store (i32.add (i32.const 0x5400) (local.get $off)) (i8x16.add (local.get $b0) (i8x16.splat (i32.add (local.get $pass) (i32.const 3)))))

        ;; Signed residual between bi-prediction and ref A
        (local.set $res_s (i8x16.sub_sat_s (local.get $bipred) (local.get $a0)))

        ;; Pairwise widening reductions: ALL FOUR extadd_pairwise ops
        (local.set $dc_u16 (i16x8.extadd_pairwise_i8x16_u (local.get $bipred)))
        (local.set $res_s16 (i16x8.extadd_pairwise_i8x16_s (local.get $res_s)))
        (local.set $dc_u32 (i32x4.extadd_pairwise_i16x8_u (local.get $dc_u16)))
        (local.set $res_s32 (i32x4.extadd_pairwise_i16x8_s (local.get $res_s16)))

        (local.set $hash_acc
          (i32.add
            (i32.rotl (local.get $hash_acc) (i32.const 5))
            (i32.xor
              (i32.add (i32x4.extract_lane 0 (local.get $dc_u32)) (i32x4.extract_lane 2 (local.get $dc_u32)))
              (i32.add (i32x4.extract_lane 1 (local.get $res_s32)) (i32x4.extract_lane 3 (local.get $res_s32)))
            )
          )
        )

        (local.set $col (i32.add (local.get $col) (i32.const 16)))
        (br_if $col_loop (i32.lt_u (local.get $col) (i32.const 64)))
      )
      (local.set $row (i32.add (local.get $row) (i32.const 1)))
      (br_if $row_loop (i32.lt_u (local.get $row) (i32.const 64)))
    )

    (local.get $hash_acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 4: 16-bit HDR Frame Temporal Bi-Prediction & Q15 Tone Shaping
  ;; Exercises i16x8.avgr_u, i16x8.q15mulr_sat_s, i32x4.dot_i16x8_s, and
  ;; i32x4.extadd_pairwise_i16x8_u / i32x4.extadd_pairwise_i16x8_s.
  ;; ----------------------------------------------------------------------------
  (func $hdr_avgr_16bit (param $pass i32) (result i32)
    (local $off i32)
    (local $ha v128)
    (local $hb v128)
    (local $hn v128)
    (local $avg1 v128)
    (local $avg2 v128)
    (local $shaped v128)
    (local $w v128)
    (local $pw_u v128)
    (local $dot_v v128)
    (local $acc i32)

    (local.set $w (v128.load (i32.add (i32.const 128) (i32.shl (i32.and (local.get $pass) (i32.const 3)) (i32.const 4)))))
    (local.set $acc (i32.const 0))
    (local.set $off (i32.const 0))
    (loop $hdr_loop
      (local.set $ha (v128.load (i32.add (i32.const 0x7400) (local.get $off))))
      (local.set $hb (v128.load (i32.add (i32.const 0x8400) (local.get $off))))
      (local.set $hn (v128.load (i32.add (i32.const 0x7400) (i32.and (i32.add (local.get $off) (i32.const 16)) (i32.const 4095)))))

      ;; 16-bit unsigned rounding average (HDR temporal + spatial blending)
      (local.set $avg1 (i16x8.avgr_u (local.get $ha) (local.get $hb)))
      (local.set $avg2 (i16x8.avgr_u (local.get $avg1) (local.get $hn)))

      ;; Signed Q15 tone-curve modulation around midpoint
      (local.set $shaped
        (i16x8.add
          (local.get $avg2)
          (i16x8.q15mulr_sat_s (i16x8.sub (local.get $ha) (local.get $hb)) (local.get $w))
        )
      )

      (v128.store (i32.add (i32.const 0x9400) (local.get $off)) (local.get $shaped))
      (v128.store (i32.add (i32.const 0x7400) (local.get $off)) (local.get $avg2))
      (v128.store (i32.add (i32.const 0x8400) (local.get $off)) (i16x8.avgr_u (local.get $hb) (local.get $shaped)))

      ;; Pairwise unsigned energy + signed dot-product projection
      (local.set $pw_u (i32x4.extadd_pairwise_i16x8_u (local.get $avg2)))
      (local.set $dot_v (i32x4.dot_i16x8_s (local.get $shaped) (local.get $w)))

      (local.set $acc
        (i32.xor
          (i32.rotl (local.get $acc) (i32.const 3))
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $pw_u)) (i32x4.extract_lane 3 (local.get $pw_u)))
            (i32.add (i32x4.extract_lane 1 (local.get $dot_v)) (i32x4.extract_lane 2 (local.get $dot_v)))
          )
        )
      )

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (br_if $hdr_loop (i32.lt_u (local.get $off) (i32.const 4096)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: runs 16 coupled DSP passes and hashes outputs
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i32)
    (local $pass i32)
    (local $hash i32)
    (local $ptr i32)

    (call $init_buffers)
    (local.set $hash (i32.const 2166136261))

    (local.set $pass (i32.const 0))
    (loop $passes
      (local.set $hash (call $fnv1a (local.get $hash) (call $q15_fir_bandpass (local.get $pass))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $dot_correlate_energy (local.get $pass))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $motion_avgr_8bit (local.get $pass))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $hdr_avgr_16bit (local.get $pass))))

      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $passes (i32.lt_u (local.get $pass) (i32.const 16)))
    )

    ;; Fold final output buffers: audio out L/R (0x2400..0x4400),
    ;; 8-bit motion out (0x6400..0x7400), 16-bit HDR out (0x9400..0xA400),
    ;; and energy accumulators (0xA400..0xAC00)
    (local.set $ptr (i32.const 0x2400))
    (loop $hash_audio
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_audio (i32.lt_u (local.get $ptr) (i32.const 0x4400)))
    )

    (local.set $ptr (i32.const 0x6400))
    (loop $hash_8bit
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_8bit (i32.lt_u (local.get $ptr) (i32.const 0x7400)))
    )

    (local.set $ptr (i32.const 0x9400))
    (loop $hash_hdr_acc
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_hdr_acc (i32.lt_u (local.get $ptr) (i32.const 0xAC00)))
    )

    (local.get $hash)
  )
)

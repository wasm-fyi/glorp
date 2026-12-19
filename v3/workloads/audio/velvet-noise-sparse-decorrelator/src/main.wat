(module
  ;; ==========================================================================
  ;; velvet-noise-sparse-decorrelator
  ;;
  ;; Ternary velvet-noise sparse stereo decorrelator & diffuse reverb tail
  ;; engine (Valimaki et al. Velvet Noise Sequence architecture).
  ;;
  ;; Features:
  ;;   - memory64: 64-bit linear memory addressing for all audio buffers,
  ;;     sparse +/-1 impulse offset tables, and 4-channel FDN delay lines.
  ;;   - extended-const: arithmetic constant expressions (i64.add, i64.mul)
  ;;     computing static buffer layout globals and data segment offsets.
  ;;
  ;; DSP Pipeline:
  ;;   1. Synthesizes 8192-sample dry transient + harmonic chord input
  ;;   2. Generates decorrelated L/R ternary velvet-noise sparse impulse
  ;;      tables (64 impulses/ch across 2048 samples, Td=32 grid, +/-1 signs,
  ;;      disjoint L/R cell offsets, block exponential decay envelopes)
  ;;   3. Direct minimal-multiplication sparse velvet convolution (8 adds/subs
  ;;      per single block-envelope multiply)
  ;;   4. 4-channel orthogonal Hadamard velvet-noise FDN reverb tail with
  ;;      1-pole HF air-absorption damping
  ;;   5. Mid-Side stereo widening + zero-lag ICCC cross-correlation analysis
  ;; ==========================================================================

  (memory i64 64) ;; 4 MiB memory64 linear address space

  ;; Layout computed via Wasm 3.0 extended-const expressions
  (global $NUM_SAMPLES   i64 (i64.const 8192))
  (global $NUM_TAPS      i64 (i64.const 64))
  (global $GRID_TD       i64 (i64.const 32))
  (global $BASE_ADDR     i64 (i64.const 0x10000))

  ;; Static segment decay gains (8 segments x f32 = 32 B) placed via extended-const offset
  (data (i64.add (i64.const 0x0800) (i64.mul (i64.const 16) (i64.const 4)))
    ;; 8 exponential segment weights: 0.72, 0.56, 0.43, 0.33, 0.25, 0.19, 0.14, 0.10
    "\8f\c2\38\3f\14\ae\0f\3f\8f\c2\dc\3e\c3\f5\a8\3e"
    "\00\00\80\3e\7b\14\42\3e\8f\c2\0f\3e\cd\cc\cc\3d"
  )
  (global $SEG_GAINS_PTR i64 (i64.add (i64.const 0x0800) (i64.mul (i64.const 16) (i64.const 4))))

  ;; Buffer addresses in memory64 using extended-const arithmetic
  ;; Input mono/dry buffer: 8192 x f32 = 32768 B
  (global $IN_BUF        i64 (i64.add (global.get $BASE_ADDR) (i64.const 0)))
  ;; Output stereo buffers L & R: 8192 x f32 each
  (global $OUT_L         i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 8192) (i64.const 4))))
  (global $OUT_R         i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 16384) (i64.const 4))))
  ;; Sparse impulse tables: 64 x i32 offsets + 64 x i32 signs (+1/-1) per channel
  (global $TAP_OFF_L     i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 24576) (i64.const 4))))
  (global $TAP_SGN_L     i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 24640) (i64.const 4))))
  (global $TAP_OFF_R     i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 24704) (i64.const 4))))
  (global $TAP_SGN_R     i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 24768) (i64.const 4))))
  ;; 4-channel Hadamard FDN delay lines (each 2048 x f32 = 8192 B, power-of-2 ring)
  (global $FDN_BASE      i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 26624) (i64.const 4))))
  ;; Sparse FDN velvet micro-taps (4 channels x 8 taps x 2 i32s)
  (global $FDN_TAPS      i64 (i64.add (global.get $BASE_ADDR) (i64.mul (i64.const 36864) (i64.const 4))))

  ;; Mutable PRNG & FDN filter state (reset on every benchmark() call)
  (global $rng           (mut i64) (i64.const 0))
  (global $lp0           (mut f32) (f32.const 0.0))
  (global $lp1           (mut f32) (f32.const 0.0))
  (global $lp2           (mut f32) (f32.const 0.0))
  (global $lp3           (mut f32) (f32.const 0.0))

  ;; --------------------------------------------------------------------------
  ;; Deterministic SplitMix64 PRNG
  ;; --------------------------------------------------------------------------
  (func $rand_u64 (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; Fast deterministic sin(x) on [-pi, pi] range-reduced
  (func $sin_f32 (param $x f32) (result f32)
    (local $k f32)
    (local $y f32)
    (local $y2 f32)
    (local.set $k (f32.nearest (f32.mul (local.get $x) (f32.const 0.15915494))))
    (local.set $y (f32.sub (local.get $x) (f32.mul (local.get $k) (f32.const 6.2831855))))
    (if (f32.gt (local.get $y) (f32.const 1.5707964))
      (then (local.set $y (f32.sub (f32.const 3.1415927) (local.get $y))))
      (else
        (if (f32.lt (local.get $y) (f32.const -1.5707964))
          (then (local.set $y (f32.sub (f32.const -3.1415927) (local.get $y)))))))
    (local.set $y2 (f32.mul (local.get $y) (local.get $y)))
    (f32.mul (local.get $y)
      (f32.add (f32.const 1.0)
        (f32.mul (local.get $y2)
          (f32.add (f32.const -0.16666667)
            (f32.mul (local.get $y2)
              (f32.add (f32.const 0.008333334)
                (f32.mul (local.get $y2) (f32.const -0.0001984127))))))))
  )

  ;; --------------------------------------------------------------------------
  ;; Generate Disjoint L/R Ternary Velvet-Noise Sparse Offset Tables
  ;; --------------------------------------------------------------------------
  (func $init_velvet_tables
    (local $m i64)
    (local $r i64)
    (local $off_l i64)
    (local $off_r i64)
    (local $sgn_l i32)
    (local $sgn_r i32)
    (local $base_pos i64)
    (local $ch i64)
    (local $t i64)
    (local $slot i64)

    (global.set $rng (i64.const 0x56454C5645543634)) ;; "VELVET64"

    (local.set $m (i64.const 0))
    (loop $l_vns
      (local.set $base_pos (i64.mul (local.get $m) (global.get $GRID_TD)))
      (local.set $r (call $rand_u64))
      (local.set $off_l (i64.and (local.get $r) (i64.const 31)))
      (local.set $off_r (i64.and (i64.shr_u (local.get $r) (i64.const 8)) (i64.const 31)))

      ;; Guarantee strictly disjoint L/R impulse arrival times within each grid cell
      (if (i64.eq (local.get $off_l) (local.get $off_r))
        (then
          (local.set $off_r (i64.and (i64.add (local.get $off_r) (i64.const 13)) (i64.const 31)))))

      ;; Ternary signs in {-1, +1} (stored as 0 for -1, 1 for +1 for branchless sign)
      (local.set $sgn_l (i32.wrap_i64 (i64.and (i64.shr_u (local.get $r) (i64.const 16)) (i64.const 1))))
      (local.set $sgn_r (i32.wrap_i64 (i64.and (i64.shr_u (local.get $r) (i64.const 17)) (i64.const 1))))

      (i32.store
        (i64.add (global.get $TAP_OFF_L) (i64.shl (local.get $m) (i64.const 2)))
        (i32.wrap_i64 (i64.add (local.get $base_pos) (local.get $off_l))))
      (i32.store
        (i64.add (global.get $TAP_SGN_L) (i64.shl (local.get $m) (i64.const 2)))
        (local.get $sgn_l))

      (i32.store
        (i64.add (global.get $TAP_OFF_R) (i64.shl (local.get $m) (i64.const 2)))
        (i32.wrap_i64 (i64.add (local.get $base_pos) (local.get $off_r))))
      (i32.store
        (i64.add (global.get $TAP_SGN_R) (i64.shl (local.get $m) (i64.const 2)))
        (local.get $sgn_r))

      (local.set $m (i64.add (local.get $m) (i64.const 1)))
      (br_if $l_vns (i64.lt_u (local.get $m) (global.get $NUM_TAPS)))
    )

    ;; Generate sparse micro-velvet diffuser taps (8 per FDN channel, 4 channels)
    (local.set $ch (i64.const 0))
    (loop $l_ch
      (local.set $t (i64.const 0))
      (loop $l_ft
        (local.set $r (call $rand_u64))
        (local.set $slot (i64.shl (i64.add (i64.shl (local.get $ch) (i64.const 3)) (local.get $t)) (i64.const 3)))
        ;; Offset inside [16 .. 511]
        (i32.store
          (i64.add (global.get $FDN_TAPS) (local.get $slot))
          (i32.wrap_i64 (i64.add (i64.mul (local.get $t) (i64.const 56)) (i64.and (local.get $r) (i64.const 47)))))
        ;; Sign bit (0 = -1, 1 = +1)
        (i32.store
          (i64.add (i64.add (global.get $FDN_TAPS) (local.get $slot)) (i64.const 4))
          (i32.wrap_i64 (i64.and (i64.shr_u (local.get $r) (i64.const 12)) (i64.const 1))))
        (local.set $t (i64.add (local.get $t) (i64.const 1)))
        (br_if $l_ft (i64.lt_u (local.get $t) (i64.const 8)))
      )
      (local.set $ch (i64.add (local.get $ch) (i64.const 1)))
      (br_if $l_ch (i64.lt_u (local.get $ch) (i64.const 4)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Synthesize 8192-Sample Dry Pluck + Chord Impulse Input Signal (48 kHz)
  ;; --------------------------------------------------------------------------
  (func $synthesize_dry_signal
    (local $n i64)
    (local $t f32)
    (local $env f32)
    (local $s f32)
    (local $decay f32)

    (local.set $decay (f32.const 1.0))
    (local.set $n (i64.const 0))
    (loop $l_in
      (local.set $t (f32.mul (f32.convert_i64_u (local.get $n)) (f32.const 2.0833333e-5)))
      ;; Active melodic pluck burst on samples [0..4095], then decay into velvet reverb tail
      (if (i64.lt_u (local.get $n) (i64.const 4096))
        (then
          ;; Re-trigger crisp percussive pluck every 1024 samples
          (if (i64.eqz (i64.and (local.get $n) (i64.const 1023)))
            (then (local.set $decay (f32.const 1.0))))
          (local.set $decay (f32.mul (local.get $decay) (f32.const 0.9978)))
          (local.set $env (local.get $decay))
          ;; Rich A-minor 9th harmonic triad + bright attack transient
          (local.set $s
            (f32.mul (local.get $env)
              (f32.add
                (f32.add
                  (f32.mul (f32.const 0.34) (call $sin_f32 (f32.mul (local.get $t) (f32.const 1382.3008)))) ;; 220 Hz
                  (f32.mul (f32.const 0.26) (call $sin_f32 (f32.mul (local.get $t) (f32.const 2073.4512))))) ;; 330 Hz
                (f32.add
                  (f32.mul (f32.const 0.22) (call $sin_f32 (f32.mul (local.get $t) (f32.const 3290.15)))) ;; 523.6 Hz
                  (f32.mul (f32.const 0.14) (call $sin_f32 (f32.mul (local.get $t) (f32.const 6208.0)))))))) ;; 988 Hz
        )
        (else
          (local.set $s (f32.const 0.0))
        )
      )
      (f32.store (i64.add (global.get $IN_BUF) (i64.shl (local.get $n) (i64.const 2))) (local.get $s))
      (local.set $n (i64.add (local.get $n) (i64.const 1)))
      (br_if $l_in (i64.lt_u (local.get $n) (global.get $NUM_SAMPLES)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Sparse Velvet-Noise Convolution (Minimal Multiplications!)
  ;; Computes sum over 8 exponential decay blocks x 8 +/-1 impulses = 64 taps
  ;; using only 8 multiplications total per sample!
  ;; --------------------------------------------------------------------------
  (func $convolve_velvet_channel (param $n i64) (param $off_tbl i64) (param $sgn_tbl i64) (result f32)
    (local $seg i64)
    (local $k i64)
    (local $idx i64)
    (local $tap_off i64)
    (local $sgn i32)
    (local $seg_sum f32)
    (local $total f32)
    (local $x f32)

    (local.set $total (f32.const 0.0))
    (local.set $seg (i64.const 0))
    (loop $l_seg
      (local.set $seg_sum (f32.const 0.0))
      (local.set $k (i64.const 0))
      (loop $l_tap
        (local.set $idx (i64.add (i64.shl (local.get $seg) (i64.const 3)) (local.get $k)))
        (local.set $tap_off
          (i64.extend_i32_u (i32.load (i64.add (local.get $off_tbl) (i64.shl (local.get $idx) (i64.const 2))))))
        (if (i64.ge_u (local.get $n) (local.get $tap_off))
          (then
            (local.set $x
              (f32.load (i64.add (global.get $IN_BUF) (i64.shl (i64.sub (local.get $n) (local.get $tap_off)) (i64.const 2)))))
            (local.set $sgn (i32.load (i64.add (local.get $sgn_tbl) (i64.shl (local.get $idx) (i64.const 2)))))
            ;; Pure addition or subtraction — zero multiply per velvet impulse!
            (if (local.get $sgn)
              (then (local.set $seg_sum (f32.add (local.get $seg_sum) (local.get $x))))
              (else (local.set $seg_sum (f32.sub (local.get $seg_sum) (local.get $x)))))
          )
        )
        (local.set $k (i64.add (local.get $k) (i64.const 1)))
        (br_if $l_tap (i64.lt_u (local.get $k) (i64.const 8)))
      )
      ;; Single block-envelope multiply for 8 impulses
      (local.set $total
        (f32.add (local.get $total)
          (f32.mul (local.get $seg_sum)
            (f32.load (i64.add (global.get $SEG_GAINS_PTR) (i64.shl (local.get $seg) (i64.const 2)))))))

      (local.set $seg (i64.add (local.get $seg) (i64.const 1)))
      (br_if $l_seg (i64.lt_u (local.get $seg) (i64.const 8)))
    )
    ;; Energy normalization (1 / sqrt(64) = 0.125)
    (f32.mul (local.get $total) (f32.const 0.125))
  )

  ;; --------------------------------------------------------------------------
  ;; Read Sparse Velvet Diffuser Output From FDN Delay Line ch in [0..3]
  ;; --------------------------------------------------------------------------
  (func $fdn_velvet_read (param $ch i64) (param $wr_pos i64) (param $base_delay i64) (result f32)
    (local $line_ptr i64)
    (local $t i64)
    (local $slot i64)
    (local $off i64)
    (local $sgn i32)
    (local $rd i64)
    (local $acc f32)
    (local $x f32)

    ;; Each delay line is 2048 f32s = 8192 bytes
    (local.set $line_ptr (i64.add (global.get $FDN_BASE) (i64.shl (local.get $ch) (i64.const 13))))
    (local.set $acc (f32.const 0.0))
    (local.set $t (i64.const 0))
    (loop $l_rd
      (local.set $slot (i64.shl (i64.add (i64.shl (local.get $ch) (i64.const 3)) (local.get $t)) (i64.const 3)))
      (local.set $off (i64.extend_i32_u (i32.load (i64.add (global.get $FDN_TAPS) (local.get $slot)))))
      (local.set $sgn (i32.load (i64.add (i64.add (global.get $FDN_TAPS) (local.get $slot)) (i64.const 4))))
      (local.set $rd (i64.and (i64.sub (local.get $wr_pos) (i64.add (local.get $base_delay) (local.get $off))) (i64.const 2047)))
      (local.set $x (f32.load (i64.add (local.get $line_ptr) (i64.shl (local.get $rd) (i64.const 2)))))
      (if (local.get $sgn)
        (then (local.set $acc (f32.add (local.get $acc) (local.get $x))))
        (else (local.set $acc (f32.sub (local.get $acc) (local.get $x)))))
      (local.set $t (i64.add (local.get $t) (i64.const 1)))
      (br_if $l_rd (i64.lt_u (local.get $t) (i64.const 8)))
    )
    ;; 1 / sqrt(8) = 0.35355338
    (f32.mul (local.get $acc) (f32.const 0.35355338))
  )

  ;; --------------------------------------------------------------------------
  ;; Full Stereo Decorrelator + 4-Ch Hadamard Velvet Reverb Pipeline
  ;; --------------------------------------------------------------------------
  (func $run_decorrelator
    (local $n i64)
    (local $wr i64)
    (local $dry f32)
    (local $dec_l f32)
    (local $dec_r f32)
    (local $d0 f32)
    (local $d1 f32)
    (local $d2 f32)
    (local $d3 f32)
    (local $h0 f32)
    (local $h1 f32)
    (local $h2 f32)
    (local $h3 f32)
    (local $wet_l f32)
    (local $wet_r f32)
    (local $mid f32)
    (local $side f32)
    (local $out_l f32)
    (local $out_r f32)

    ;; Zero FDN delay lines (4 x 8192 = 32768 B) and damping filter states
    (memory.fill (global.get $FDN_BASE) (i32.const 0) (i64.const 32768))
    (global.set $lp0 (f32.const 0.0))
    (global.set $lp1 (f32.const 0.0))
    (global.set $lp2 (f32.const 0.0))
    (global.set $lp3 (f32.const 0.0))

    (local.set $n (i64.const 0))
    (loop $l_proc
      (local.set $dry (f32.load (i64.add (global.get $IN_BUF) (i64.shl (local.get $n) (i64.const 2)))))

      ;; Stage 1: Early ternary velvet-noise stereo decorrelation
      (local.set $dec_l (call $convolve_velvet_channel (local.get $n) (global.get $TAP_OFF_L) (global.get $TAP_SGN_L)))
      (local.set $dec_r (call $convolve_velvet_channel (local.get $n) (global.get $TAP_OFF_R) (global.get $TAP_SGN_R)))

      ;; Stage 2: 4-channel Hadamard Velvet FDN diffuse tail
      ;; Prime base delays: 521, 677, 829, 1013 samples
      (local.set $wr (i64.and (local.get $n) (i64.const 2047)))
      (local.set $d0 (call $fdn_velvet_read (i64.const 0) (local.get $wr) (i64.const 521)))
      (local.set $d1 (call $fdn_velvet_read (i64.const 1) (local.get $wr) (i64.const 677)))
      (local.set $d2 (call $fdn_velvet_read (i64.const 2) (local.get $wr) (i64.const 829)))
      (local.set $d3 (call $fdn_velvet_read (i64.const 3) (local.get $wr) (i64.const 1013)))

      ;; 1-pole HF damping filter (alpha = 0.32) + feedback decay (0.78)
      (global.set $lp0 (f32.add (f32.mul (f32.const 0.68) (local.get $d0)) (f32.mul (f32.const 0.32) (global.get $lp0))))
      (global.set $lp1 (f32.add (f32.mul (f32.const 0.68) (local.get $d1)) (f32.mul (f32.const 0.32) (global.get $lp1))))
      (global.set $lp2 (f32.add (f32.mul (f32.const 0.68) (local.get $d2)) (f32.mul (f32.const 0.32) (global.get $lp2))))
      (global.set $lp3 (f32.add (f32.mul (f32.const 0.68) (local.get $d3)) (f32.mul (f32.const 0.32) (global.get $lp3))))

      ;; Orthogonal 4x4 Hadamard feedback mixing (pure adds/subs + 0.39 gain)
      (local.set $h0 (f32.mul (f32.const 0.39) (f32.add (f32.add (global.get $lp0) (global.get $lp1)) (f32.add (global.get $lp2) (global.get $lp3)))))
      (local.set $h1 (f32.mul (f32.const 0.39) (f32.add (f32.sub (global.get $lp0) (global.get $lp1)) (f32.sub (global.get $lp2) (global.get $lp3)))))
      (local.set $h2 (f32.mul (f32.const 0.39) (f32.sub (f32.add (global.get $lp0) (global.get $lp1)) (f32.add (global.get $lp2) (global.get $lp3)))))
      (local.set $h3 (f32.mul (f32.const 0.39) (f32.sub (f32.sub (global.get $lp0) (global.get $lp1)) (f32.sub (global.get $lp2) (global.get $lp3)))))

      ;; Write decorrelated injection + Hadamard feedback into the 4 FDN rings
      (f32.store (i64.add (global.get $FDN_BASE) (i64.shl (local.get $wr) (i64.const 2)))
                 (f32.add (local.get $h0) (local.get $dec_l)))
      (f32.store (i64.add (i64.add (global.get $FDN_BASE) (i64.const 8192)) (i64.shl (local.get $wr) (i64.const 2)))
                 (f32.add (local.get $h1) (local.get $dec_r)))
      (f32.store (i64.add (i64.add (global.get $FDN_BASE) (i64.const 16384)) (i64.shl (local.get $wr) (i64.const 2)))
                 (f32.add (local.get $h2) (f32.sub (local.get $dec_l) (local.get $dec_r))))
      (f32.store (i64.add (i64.add (global.get $FDN_BASE) (i64.const 24576)) (i64.shl (local.get $wr) (i64.const 2)))
                 (f32.add (local.get $h3) (f32.add (local.get $dec_l) (local.get $dec_r))))

      ;; Stage 3: Combine dry + early velvet decorrelator + late FDN tail + Mid-Side widening
      (local.set $wet_l (f32.add (f32.mul (f32.const 0.55) (local.get $dec_l)) (f32.mul (f32.const 0.28) (f32.add (local.get $d0) (local.get $d2)))))
      (local.set $wet_r (f32.add (f32.mul (f32.const 0.55) (local.get $dec_r)) (f32.mul (f32.const 0.28) (f32.sub (local.get $d1) (local.get $d3)))))

      (local.set $out_l (f32.add (f32.mul (f32.const 0.55) (local.get $dry)) (local.get $wet_l)))
      (local.set $out_r (f32.add (f32.mul (f32.const 0.55) (local.get $dry)) (local.get $wet_r)))

      ;; Mid-Side stereo width = 1.35
      (local.set $mid (f32.mul (f32.const 0.5) (f32.add (local.get $out_l) (local.get $out_r))))
      (local.set $side (f32.mul (f32.const 0.675) (f32.sub (local.get $out_l) (local.get $out_r))))
      (f32.store (i64.add (global.get $OUT_L) (i64.shl (local.get $n) (i64.const 2))) (f32.add (local.get $mid) (local.get $side)))
      (f32.store (i64.add (global.get $OUT_R) (i64.shl (local.get $n) (i64.const 2))) (f32.sub (local.get $mid) (local.get $side)))

      (local.set $n (i64.add (local.get $n) (i64.const 1)))
      (br_if $l_proc (i64.lt_u (local.get $n) (global.get $NUM_SAMPLES)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $n i64)
    (local $l f32)
    (local $r f32)
    (local $sum_ll f32)
    (local $sum_rr f32)
    (local $sum_lr f32)
    (local $iccc f32)
    (local $ql i32)
    (local $qr i32)
    (local $h i64)

    (call $init_velvet_tables)
    (call $synthesize_dry_signal)
    (call $run_decorrelator)

    ;; Compute stereo cross-correlation metric (ICCC) & FNV-1a 64-bit checksum
    (local.set $h (i64.const 14695981039346656037))
    (local.set $sum_ll (f32.const 1.0e-6))
    (local.set $sum_rr (f32.const 1.0e-6))
    (local.set $sum_lr (f32.const 0.0))

    (local.set $n (i64.const 0))
    (loop $l_chk
      (local.set $l (f32.load (i64.add (global.get $OUT_L) (i64.shl (local.get $n) (i64.const 2)))))
      (local.set $r (f32.load (i64.add (global.get $OUT_R) (i64.shl (local.get $n) (i64.const 2)))))
      (local.set $sum_ll (f32.add (local.get $sum_ll) (f32.mul (local.get $l) (local.get $l))))
      (local.set $sum_rr (f32.add (local.get $sum_rr) (f32.mul (local.get $r) (local.get $r))))
      (local.set $sum_lr (f32.add (local.get $sum_lr) (f32.mul (local.get $l) (local.get $r))))

      ;; Clamp to [-1, 1] and quantize to 16-bit PCM
      (local.set $ql (i32.trunc_sat_f32_s (f32.mul (f32.min (f32.max (local.get $l) (f32.const -1.0)) (f32.const 1.0)) (f32.const 32767.0))))
      (local.set $qr (i32.trunc_sat_f32_s (f32.mul (f32.min (f32.max (local.get $r) (f32.const -1.0)) (f32.const 1.0)) (f32.const 32767.0))))

      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32.and (local.get $ql) (i32.const 0xFFFF)))) (i64.const 1099511628211)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32.and (local.get $qr) (i32.const 0xFFFF)))) (i64.const 1099511628211)))

      (local.set $n (i64.add (local.get $n) (i64.const 1)))
      (br_if $l_chk (i64.lt_u (local.get $n) (global.get $NUM_SAMPLES)))
    )

    ;; Mix stereo decorrelation ICCC into final checksum
    (local.set $iccc (f32.div (local.get $sum_lr) (f32.sqrt (f32.mul (local.get $sum_ll) (local.get $sum_rr)))))
    (local.set $ql (i32.trunc_sat_f32_s (f32.mul (local.get $iccc) (f32.const 100000.0))))
    (i64.mul (i64.xor (local.get $h) (i64.extend_i32_s (local.get $ql))) (i64.const 1099511628211))
  )
)

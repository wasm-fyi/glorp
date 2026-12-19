(module
  ;; ==========================================================================
  ;; rnnoise-gru-spectral-denoise
  ;;
  ;; Bark-band GRU recurrent neural spectral noise suppressor (RNNoise-style).
  ;; Real-time 256-point STFT (50% overlap-add), 22-band Bark/ERB triangular
  ;; filterbank, 6-coefficient DCT cepstrum + temporal delta/delta-delta +
  ;; pitch-comb correlation (42 input features), 3-layer quantized int8/u7 +
  ;; f32 recurrent GRU network (VAD GRU 24, Noise GRU 48, Denoise GRU 64),
  ;; ERB gain post-filter, and IFFT overlap-add speech reconstruction.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - relaxed-simd: i32x4.relaxed_dot_i8x16_i7x16_add_s (quantized GEMV),
  ;;                   i32x4.relaxed_trunc_f32x4_s (activation quantization),
  ;;                   i8x16.relaxed_laneselect (branchless clamping/gating)
  ;;   - branch-hinting: @metadata.code.branch_hint on hot FFT/GRU/DSP loops
  ;;                     and cold guard/edge branches
  ;; ==========================================================================

  (memory 48) ;; 3 MiB linear memory

  ;; --------------------------------------------------------------------------
  ;; Static Memory Layout Constants
  ;; --------------------------------------------------------------------------
  ;; 0x00000: Bark/ERB 22-band FFT bin boundaries (23 x i32 = 92 bytes)
  (data (i32.const 0x00000)
    "\00\00\00\00\01\00\00\00\02\00\00\00\03\00\00\00"
    "\04\00\00\00\05\00\00\00\06\00\00\00\07\00\00\00"
    "\08\00\00\00\0a\00\00\00\0c\00\00\00\0e\00\00\00"
    "\10\00\00\00\14\00\00\00\18\00\00\00\1c\00\00\00"
    "\22\00\00\00\28\00\00\00\30\00\00\00\3c\00\00\00"
    "\4c\00\00\00\62\00\00\00\80\00\00\00"
  )

  ;; Tables (initialized deterministically at start of benchmark)
  (global $BAND_BINS     i32 (i32.const 0x00000)) ;; 23 x i32
  (global $WIN_TBL       i32 (i32.const 0x00100)) ;; 256 x f32 (1024 B)
  (global $TWID_COS      i32 (i32.const 0x00500)) ;; 128 x f32 (512 B)
  (global $TWID_SIN      i32 (i32.const 0x00700)) ;; 128 x f32 (512 B)
  (global $DCT_MAT       i32 (i32.const 0x00900)) ;; 6 x 22 x f32 (528 B)
  (global $BITREV_TBL    i32 (i32.const 0x00C00)) ;; 256 x i32 (1024 B)

  ;; STFT & DSP working buffers
  (global $FFT_RE        i32 (i32.const 0x02000)) ;; 256 x f32
  (global $FFT_IM        i32 (i32.const 0x02400)) ;; 256 x f32
  (global $IN_PREV       i32 (i32.const 0x02800)) ;; 128 x f32
  (global $OLA_BUF       i32 (i32.const 0x02C00)) ;; 128 x f32
  (global $PITCH_RING    i32 (i32.const 0x03000)) ;; 512 x f32 (2048 B)
  (global $PITCH_RE      i32 (i32.const 0x03800)) ;; 256 x f32
  (global $PITCH_IM      i32 (i32.const 0x03C00)) ;; 256 x f32

  ;; Bark band & feature buffers
  (global $EX_BAND       i32 (i32.const 0x04000)) ;; 22 x f32
  (global $EP_BAND       i32 (i32.const 0x04080)) ;; 22 x f32
  (global $EXP_BAND      i32 (i32.const 0x04100)) ;; 22 x f32
  (global $LY_BAND       i32 (i32.const 0x04180)) ;; 22 x f32
  (global $GAIN_BAND     i32 (i32.const 0x04200)) ;; 24 x f32 (22 active)
  (global $PREV_GAIN     i32 (i32.const 0x04280)) ;; 24 x f32
  (global $BIN_GAIN      i32 (i32.const 0x04300)) ;; 132 x f32 (129 active)
  (global $FEAT_F32      i32 (i32.const 0x04600)) ;; 48 x f32 (42 active)
  (global $CEP_HIST      i32 (i32.const 0x04800)) ;; 8 x 6 x f32 (192 B)
  (global $NOISE_FLOOR   i32 (i32.const 0x04900)) ;; 22 x f32

  ;; Neural network activation & GRU state buffers
  (global $DENSE_IN_OUT  i32 (i32.const 0x05000)) ;; 32 x f32 (24 active)
  (global $VAD_H         i32 (i32.const 0x05100)) ;; 32 x f32 (24 active)
  (global $NOISE_IN      i32 (i32.const 0x05200)) ;; 96 x f32 (90 active)
  (global $NOISE_H       i32 (i32.const 0x05400)) ;; 48 x f32 (48 active)
  (global $DENOISE_IN    i32 (i32.const 0x05600)) ;; 128 x f32 (114 active)
  (global $DENOISE_H     i32 (i32.const 0x05800)) ;; 64 x f32 (64 active)
  (global $GRU_IN_PROJ   i32 (i32.const 0x05A00)) ;; 192 x f32 (3*64 = 768 B)
  (global $GRU_REC_PROJ  i32 (i32.const 0x05E00)) ;; 192 x f32 (768 B)
  (global $GRU_GATE_Z    i32 (i32.const 0x06200)) ;; 64 x f32
  (global $GRU_GATE_R    i32 (i32.const 0x06300)) ;; 64 x f32
  (global $GRU_RH        i32 (i32.const 0x06400)) ;; 64 x f32
  (global $Q_BUF_A       i32 (i32.const 0x06600)) ;; 128 x i8 (u7 quantized)
  (global $Q_BUF_B       i32 (i32.const 0x06700)) ;; 128 x i8 (u7 quantized)
  (global $ERB_RAW       i32 (i32.const 0x06800)) ;; 24 x f32

  ;; Quantized int8 weights, f32 biases, i32 row sums (starts at 0x10000)
  ;; Dense input: 24 x 48 = 1152 B
  (global $W_DENSE_IN    i32 (i32.const 0x10000))
  (global $B_DENSE_IN    i32 (i32.const 0x10500)) ;; 24 x f32
  (global $S_DENSE_IN    i32 (i32.const 0x10600)) ;; 24 x i32

  ;; VAD GRU: units=24 (padded 32), in=32
  ;; W_in: 72 x 32 = 2304 B, W_rec: 72 x 32 = 2304 B
  (global $W_VAD_IN      i32 (i32.const 0x11000))
  (global $B_VAD_IN      i32 (i32.const 0x11A00)) ;; 72 x f32
  (global $S_VAD_IN      i32 (i32.const 0x11C00)) ;; 72 x i32
  (global $W_VAD_REC     i32 (i32.const 0x12000))
  (global $B_VAD_REC     i32 (i32.const 0x12A00)) ;; 72 x f32
  (global $S_VAD_REC     i32 (i32.const 0x12C00)) ;; 72 x i32
  (global $W_VAD_OUT     i32 (i32.const 0x12E00)) ;; 24 x f32

  ;; Noise GRU: units=48, in=96
  ;; W_in: 144 x 96 = 13824 B, W_rec: 144 x 48 = 6912 B
  (global $W_NOISE_IN    i32 (i32.const 0x14000))
  (global $B_NOISE_IN    i32 (i32.const 0x17800)) ;; 144 x f32
  (global $S_NOISE_IN    i32 (i32.const 0x17B00)) ;; 144 x i32
  (global $W_NOISE_REC   i32 (i32.const 0x18000))
  (global $B_NOISE_REC   i32 (i32.const 0x19C00)) ;; 144 x f32
  (global $S_NOISE_REC   i32 (i32.const 0x19F00)) ;; 144 x i32

  ;; Denoise GRU: units=64, in=128
  ;; W_in: 192 x 128 = 24576 B, W_rec: 192 x 64 = 12288 B
  (global $W_DENOISE_IN  i32 (i32.const 0x1C000))
  (global $B_DENOISE_IN  i32 (i32.const 0x22400)) ;; 192 x f32
  (global $S_DENOISE_IN  i32 (i32.const 0x22800)) ;; 192 x i32
  (global $W_DENOISE_REC i32 (i32.const 0x23000))
  (global $B_DENOISE_REC i32 (i32.const 0x26400)) ;; 192 x f32
  (global $S_DENOISE_REC i32 (i32.const 0x26800)) ;; 192 x i32

  ;; ERB Gain Output Dense: 24 x 64 = 1536 B
  (global $W_GAIN_OUT    i32 (i32.const 0x27000))
  (global $B_GAIN_OUT    i32 (i32.const 0x27700)) ;; 24 x f32
  (global $S_GAIN_OUT    i32 (i32.const 0x27800)) ;; 24 x i32

  ;; Audio stream buffers (128 frames * 128 samples = 16384 f32 = 65536 B)
  (global $AUDIO_IN      i32 (i32.const 0x30000)) ;; 16384 x f32 (0x10000 B)
  (global $AUDIO_OUT     i32 (i32.const 0x40000)) ;; 16384 x f32 (0x10000 B)

  (global $NUM_FRAMES    i32 (i32.const 128))
  (global $HOP_SIZE      i32 (i32.const 128))
  (global $FFT_SIZE      i32 (i32.const 256))
  (global $NB_BANDS      i32 (i32.const 22))

  ;; Mutable state (explicitly reset on every benchmark() call)
  (global $rng           (mut i32) (i32.const 0))
  (global $cep_idx       (mut i32) (i32.const 0))
  (global $pitch_pos     (mut i32) (i32.const 0))
  (global $vad_ema       (mut f32) (f32.const 0.5))

  ;; --------------------------------------------------------------------------
  ;; Deterministic xorshift32 PRNG
  ;; --------------------------------------------------------------------------
  (func $rand_u32 (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  ;; Uniform float in [-1.0, 1.0]
  (func $rand_f32 (result f32)
    (local $u i32)
    (local.set $u (i32.and (call $rand_u32) (i32.const 0x00FFFFFF)))
    (f32.sub
      (f32.mul (f32.convert_i32_u (local.get $u)) (f32.const 1.1920928955078125e-7))
      (f32.const 1.0))
  )

  ;; --------------------------------------------------------------------------
  ;; Pure IEEE-754 Deterministic Transcendental Math (zero host imports)
  ;; --------------------------------------------------------------------------

  ;; Range-reduced sin(x) using 7th-order minimax polynomial on [-pi/2, pi/2]
  (func $sin_f32 (param $x f32) (result f32)
    (local $k f32)
    (local $y f32)
    (local $y2 f32)
    ;; Reduce x to [-pi, pi]
    (local.set $k (f32.nearest (f32.mul (local.get $x) (f32.const 0.15915494309189535))))
    (local.set $y (f32.sub (local.get $x) (f32.mul (local.get $k) (f32.const 6.283185307179586))))
    ;; Fold into [-pi/2, pi/2]
    (f32.gt (local.get $y) (f32.const 1.5707963267948966))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (local.set $y (f32.sub (f32.const 3.141592653589793) (local.get $y)))
      )
      (else
        (f32.lt (local.get $y) (f32.const -1.5707963267948966))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $y (f32.sub (f32.const -3.141592653589793) (local.get $y)))
          )
        )
      )
    )
    (local.set $y2 (f32.mul (local.get $y) (local.get $y)))
    ;; y * (1 - y^2/6 + y^4/120 - y^6/5040)
    (f32.mul
      (local.get $y)
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $y2)
          (f32.add
            (f32.const -0.16666667)
            (f32.mul
              (local.get $y2)
              (f32.add
                (f32.const 0.008333334)
                (f32.mul (local.get $y2) (f32.const -0.0001984127))))))))
  )

  (func $cos_f32 (param $x f32) (result f32)
    (call $sin_f32 (f32.add (local.get $x) (f32.const 1.5707963267948966)))
  )

  ;; Fast bit-exact exp(x), clamped to [-20, 20]
  (func $exp_f32 (param $x f32) (result f32)
    (local $xc f32)
    (local $kf f32)
    (local $k i32)
    (local $r f32)
    (local $poly f32)
    (local $scale f32)
    (local.set $xc (f32.min (f32.max (local.get $x) (f32.const -20.0)) (f32.const 20.0)))
    (local.set $kf (f32.nearest (f32.mul (local.get $xc) (f32.const 1.4426950408889634))))
    (local.set $k (i32.trunc_sat_f32_s (local.get $kf)))
    (local.set $r (f32.sub (local.get $xc) (f32.mul (local.get $kf) (f32.const 0.6931471805599453))))
    ;; Horner polynomial for exp(r) on [-ln2/2, ln2/2]
    (local.set $poly
      (f32.add (f32.const 1.0)
        (f32.mul (local.get $r)
          (f32.add (f32.const 1.0)
            (f32.mul (local.get $r)
              (f32.add (f32.const 0.5)
                (f32.mul (local.get $r)
                  (f32.add (f32.const 0.16666667)
                    (f32.mul (local.get $r)
                      (f32.add (f32.const 0.041666668)
                        (f32.mul (local.get $r) (f32.const 0.008333334))))))))))))
    (local.set $scale
      (f32.reinterpret_i32 (i32.shl (i32.add (local.get $k) (i32.const 127)) (i32.const 23))))
    (f32.mul (local.get $poly) (local.get $scale))
  )

  ;; Fast deterministic natural logarithm ln(x), clamped x >= 1e-10
  (func $log_f32 (param $x f32) (result f32)
    (local $xc f32)
    (local $bits i32)
    (local $exp_i i32)
    (local $m f32)
    (local $t f32)
    (local $t2 f32)
    (local $ln_m f32)
    (local.set $xc (f32.max (local.get $x) (f32.const 1.0e-10)))
    (local.set $bits (i32.reinterpret_f32 (local.get $xc)))
    (local.set $exp_i (i32.sub (i32.shr_u (local.get $bits) (i32.const 23)) (i32.const 127)))
    ;; Reconstruct mantissa m in [1.0, 2.0)
    (local.set $m
      (f32.reinterpret_i32
        (i32.or (i32.and (local.get $bits) (i32.const 0x007FFFFF)) (i32.const 0x3F800000))))
    (local.set $t (f32.div (f32.sub (local.get $m) (f32.const 1.0)) (f32.add (local.get $m) (f32.const 1.0))))
    (local.set $t2 (f32.mul (local.get $t) (local.get $t)))
    (local.set $ln_m
      (f32.mul
        (f32.mul (f32.const 2.0) (local.get $t))
        (f32.add (f32.const 1.0)
          (f32.mul (local.get $t2)
            (f32.add (f32.const 0.33333334)
              (f32.mul (local.get $t2)
                (f32.add (f32.const 0.2)
                  (f32.mul (local.get $t2) (f32.const 0.14285715)))))))))
    (f32.add (f32.mul (f32.convert_i32_s (local.get $exp_i)) (f32.const 0.69314718)) (local.get $ln_m))
  )

  ;; Numerically stable tanh(x)
  (func $tanh_f32 (param $x f32) (result f32)
    (local $ax f32)
    (local $e f32)
    (local $t f32)
    (local.set $ax (f32.abs (local.get $x)))
    (local.set $e (call $exp_f32 (f32.mul (f32.const -2.0) (local.get $ax))))
    (local.set $t (f32.div (f32.sub (f32.const 1.0) (local.get $e)) (f32.add (f32.const 1.0) (local.get $e))))
    (f32.copysign (local.get $t) (local.get $x))
  )

  ;; Numerically stable sigmoid(x)
  (func $sigmoid_f32 (param $x f32) (result f32)
    (f32.div (f32.const 1.0) (f32.add (f32.const 1.0) (call $exp_f32 (f32.neg (local.get $x)))))
  )

  ;; --------------------------------------------------------------------------
  ;; Precompute DSP Tables: Sine Window, FFT Twiddles, Bit-Reversal, DCT-II
  ;; --------------------------------------------------------------------------
  (func $init_dsp_tables
    (local $i i32)
    (local $k i32)
    (local $b i32)
    (local $rev i32)
    (local $ang f32)
    (local $val f32)

    ;; 256-sample Vorbis/Sine COLA window + bit-reversal table
    (local.set $i (i32.const 0))
    (loop $l_win
      (local.set $ang
        (f32.mul
          (f32.const 3.141592653589793)
          (f32.div (f32.add (f32.convert_i32_u (local.get $i)) (f32.const 0.5)) (f32.const 256.0))))
      (f32.store
        (i32.add (global.get $WIN_TBL) (i32.shl (local.get $i) (i32.const 2)))
        (call $sin_f32 (local.get $ang)))

      ;; 8-bit reversal of $i
      (local.set $rev (i32.const 0))
      (local.set $k (local.get $i))
      (local.set $b (i32.const 0))
      (loop $l_rev
        (local.set $rev (i32.or (i32.shl (local.get $rev) (i32.const 1)) (i32.and (local.get $k) (i32.const 1))))
        (local.set $k (i32.shr_u (local.get $k) (i32.const 1)))
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (i32.lt_u (local.get $b) (i32.const 8))
        (@metadata.code.branch_hint "\01")
        (br_if $l_rev)
      )
      (i32.store
        (i32.add (global.get $BITREV_TBL) (i32.shl (local.get $i) (i32.const 2)))
        (local.get $rev))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $l_win)
    )

    ;; 128 FFT twiddle factors: exp(-2*pi*i*k/256)
    (local.set $i (i32.const 0))
    (loop $l_twid
      (local.set $ang (f32.mul (f32.const -0.02454369260617026) (f32.convert_i32_u (local.get $i))))
      (f32.store
        (i32.add (global.get $TWID_COS) (i32.shl (local.get $i) (i32.const 2)))
        (call $cos_f32 (local.get $ang)))
      (f32.store
        (i32.add (global.get $TWID_SIN) (i32.shl (local.get $i) (i32.const 2)))
        (call $sin_f32 (local.get $ang)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 128))
      (@metadata.code.branch_hint "\01")
      (br_if $l_twid)
    )

    ;; 6 x 22 orthonormal DCT-II matrix for Bark cepstral features
    (local.set $k (i32.const 0))
    (loop $l_dct_k
      (local.set $i (i32.const 0))
      (loop $l_dct_i
        (local.set $ang
          (f32.mul
            (f32.mul (f32.const 0.14279966607226333) (f32.convert_i32_u (local.get $k)))
            (f32.add (f32.convert_i32_u (local.get $i)) (f32.const 0.5))))
        (local.set $val (f32.mul (call $cos_f32 (local.get $ang)) (f32.const 0.30151134)))
        (i32.eqz (local.get $k))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $val (f32.mul (local.get $val) (f32.const 0.70710678)))
          )
        )
        (f32.store
          (i32.add
            (global.get $DCT_MAT)
            (i32.shl (i32.add (i32.mul (local.get $k) (i32.const 22)) (local.get $i)) (i32.const 2)))
          (local.get $val))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (i32.const 22))
        (@metadata.code.branch_hint "\01")
        (br_if $l_dct_i)
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (i32.const 6))
      (@metadata.code.branch_hint "\01")
      (br_if $l_dct_k)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Quantized Weight Matrix Initializer
  ;; Generates deterministic signed int8 weights [-96, 96], exact row sums
  ;; (for zero-point subtraction in int8 x u7 relaxed dot product), and biases.
  ;; --------------------------------------------------------------------------
  (func $init_qmatrix
    (param $w_addr i32) (param $b_addr i32) (param $s_addr i32)
    (param $rows i32) (param $cols_active i32) (param $cols_pad i32)
    (param $bias_off f32) (param $diag_boost i32)
    (local $r i32)
    (local $c i32)
    (local $row_ptr i32)
    (local $rsum i32)
    (local $w i32)
    (local $u i32)

    (local.set $r (i32.const 0))
    (loop $l_row
      (local.set $row_ptr (i32.add (local.get $w_addr) (i32.mul (local.get $r) (local.get $cols_pad))))
      (local.set $rsum (i32.const 0))
      (local.set $c (i32.const 0))
      (loop $l_col
        (i32.lt_u (local.get $c) (local.get $cols_active))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            ;; Pseudo-Gaussian weight via sum of 3 uniform signed components
            (local.set $u (call $rand_u32))
            (local.set $w
              (i32.sub
                (i32.add
                  (i32.add
                    (i32.and (local.get $u) (i32.const 63))
                    (i32.and (i32.shr_u (local.get $u) (i32.const 8)) (i32.const 63)))
                  (i32.and (i32.shr_u (local.get $u) (i32.const 16)) (i32.const 63)))
                (i32.const 95)))
            ;; Structured spectral/recurrent prior along modular diagonal
            (i32.and
              (i32.ne (local.get $diag_boost) (i32.const 0))
              (i32.eq (i32.rem_u (local.get $r) (local.get $cols_active)) (local.get $c)))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                (local.set $w (i32.add (local.get $w) (local.get $diag_boost)))
              )
            )
            ;; Clamp signed int8 into [-120, 120]
            (i32.gt_s (local.get $w) (i32.const 120))
            (@metadata.code.branch_hint "\00")
            (if (then (local.set $w (i32.const 120))))
            (i32.lt_s (local.get $w) (i32.const -120))
            (@metadata.code.branch_hint "\00")
            (if (then (local.set $w (i32.const -120))))
          )
          (else
            ;; Zero padding columns beyond cols_active
            (local.set $w (i32.const 0))
          )
        )
        (i32.store8 (i32.add (local.get $row_ptr) (local.get $c)) (local.get $w))
        (local.set $rsum (i32.add (local.get $rsum) (local.get $w)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (i32.lt_u (local.get $c) (local.get $cols_pad))
        (@metadata.code.branch_hint "\01")
        (br_if $l_col)
      )
      (i32.store (i32.add (local.get $s_addr) (i32.shl (local.get $r) (i32.const 2))) (local.get $rsum))
      (f32.store
        (i32.add (local.get $b_addr) (i32.shl (local.get $r) (i32.const 2)))
        (f32.add (local.get $bias_off) (f32.mul (call $rand_f32) (f32.const 0.25))))
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (i32.lt_u (local.get $r) (local.get $rows))
      (@metadata.code.branch_hint "\01")
      (br_if $l_row)
    )
  )

  (func $init_network_weights
    (local $i i32)
    ;; Seed dedicated weight PRNG
    (global.set $rng (i32.const 0x524E4E33)) ;; "RNN3"

    ;; Input dense: 24 x 42 (padded 48)
    (call $init_qmatrix
      (global.get $W_DENSE_IN) (global.get $B_DENSE_IN) (global.get $S_DENSE_IN)
      (i32.const 24) (i32.const 42) (i32.const 48) (f32.const 0.0) (i32.const 28))

    ;; VAD GRU: 72 x 24 (padded 32) input & recurrent
    (call $init_qmatrix
      (global.get $W_VAD_IN) (global.get $B_VAD_IN) (global.get $S_VAD_IN)
      (i32.const 72) (i32.const 24) (i32.const 32) (f32.const -0.15) (i32.const 20))
    (call $init_qmatrix
      (global.get $W_VAD_REC) (global.get $B_VAD_REC) (global.get $S_VAD_REC)
      (i32.const 72) (i32.const 24) (i32.const 32) (f32.const 0.10) (i32.const 24))

    ;; VAD linear readout weights (24 x f32)
    (local.set $i (i32.const 0))
    (loop $l_vout
      (f32.store
        (i32.add (global.get $W_VAD_OUT) (i32.shl (local.get $i) (i32.const 2)))
        (f32.mul (call $rand_f32) (f32.const 0.45)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 24))
      (@metadata.code.branch_hint "\01")
      (br_if $l_vout)
    )

    ;; Noise GRU: 144 x 90 (padded 96) input, 144 x 48 recurrent
    (call $init_qmatrix
      (global.get $W_NOISE_IN) (global.get $B_NOISE_IN) (global.get $S_NOISE_IN)
      (i32.const 144) (i32.const 90) (i32.const 96) (f32.const -0.1) (i32.const 16))
    (call $init_qmatrix
      (global.get $W_NOISE_REC) (global.get $B_NOISE_REC) (global.get $S_NOISE_REC)
      (i32.const 144) (i32.const 48) (i32.const 48) (f32.const 0.15) (i32.const 22))

    ;; Denoise GRU: 192 x 114 (padded 128) input, 192 x 64 recurrent
    (call $init_qmatrix
      (global.get $W_DENOISE_IN) (global.get $B_DENOISE_IN) (global.get $S_DENOISE_IN)
      (i32.const 192) (i32.const 114) (i32.const 128) (f32.const -0.05) (i32.const 18))
    (call $init_qmatrix
      (global.get $W_DENOISE_REC) (global.get $B_DENOISE_REC) (global.get $S_DENOISE_REC)
      (i32.const 192) (i32.const 64) (i32.const 64) (f32.const 0.12) (i32.const 20))

    ;; ERB Gain Output Dense: 22 (padded 24) x 64
    (call $init_qmatrix
      (global.get $W_GAIN_OUT) (global.get $B_GAIN_OUT) (global.get $S_GAIN_OUT)
      (i32.const 24) (i32.const 64) (i32.const 64) (f32.const 0.25) (i32.const 26))
  )

  ;; --------------------------------------------------------------------------
  ;; Synthesize Realistic 16 kHz Speech + Non-Stationary Noise Stream
  ;; 16384 samples (128 frames): pitched voiced speech formants (F0 ~ 135-185Hz
  ;; + harmonics + consonant fricatives + speech pauses) mixed with colored fan
  ;; hum, babble modulation, and transient impulse clicks.
  ;; --------------------------------------------------------------------------
  (func $synthesize_noisy_speech
    (local $n i32)
    (local $t f32)
    (local $phase_f0 f32)
    (local $phase_f1 f32)
    (local $phase_f2 f32)
    (local $f0 f32)
    (local $env f32)
    (local $voice f32)
    (local $noise f32)
    (local $lp_noise f32)
    (local $frame_id i32)
    (local $in_speech i32)
    (local $r f32)

    (global.set $rng (i32.const 0x7A91D3C5))
    (local.set $phase_f0 (f32.const 0.0))
    (local.set $phase_f1 (f32.const 0.0))
    (local.set $phase_f2 (f32.const 0.0))
    (local.set $lp_noise (f32.const 0.0))

    (local.set $n (i32.const 0))
    (loop $l_samp
      (local.set $t (f32.mul (f32.convert_i32_u (local.get $n)) (f32.const 0.0000625))) ;; n / 16000
      (local.set $frame_id (i32.shr_u (local.get $n) (i32.const 7)))

      ;; Syllable activity envelope: alternating speech bursts and noise-only pauses
      (local.set $in_speech
        (i32.lt_u (i32.rem_u (local.get $frame_id) (i32.const 32)) (i32.const 20)))

      ;; Intonation pitch contour F0 in [135 Hz, 185 Hz]
      (local.set $f0
        (f32.add (f32.const 158.0) (f32.mul (f32.const 24.0) (call $sin_f32 (f32.mul (local.get $t) (f32.const 11.5))))))
      (local.set $phase_f0
        (f32.add (local.get $phase_f0) (f32.mul (local.get $f0) (f32.const 0.0003926991)))) ;; 2*pi*f0/16000
      (local.set $phase_f1
        (f32.add (local.get $phase_f1) (f32.const 0.255))) ;; F1 ~ 650 Hz
      (local.set $phase_f2
        (f32.add (local.get $phase_f2) (f32.const 0.726))) ;; F2 ~ 1850 Hz

      (local.get $in_speech)
      (@metadata.code.branch_hint "\01")
      (if
        (then
          (local.set $env
            (f32.add (f32.const 0.55)
              (f32.mul (f32.const 0.45) (call $sin_f32 (f32.mul (local.get $t) (f32.const 29.0))))))
          ;; Voiced harmonic stack modulated by vowel formants
          (local.set $voice
            (f32.mul (local.get $env)
              (f32.add
                (f32.add
                  (f32.mul (f32.const 0.35) (call $sin_f32 (local.get $phase_f0)))
                  (f32.mul (f32.const 0.28) (call $sin_f32 (f32.mul (local.get $phase_f0) (f32.const 2.0)))))
                (f32.add
                  (f32.mul (f32.const 0.22) (call $sin_f32 (local.get $phase_f1)))
                  (f32.mul (f32.const 0.15) (call $sin_f32 (local.get $phase_f2)))))))
        )
        (else
          (local.set $voice (f32.const 0.0))
        )
      )

      ;; Non-stationary background noise: pink-filtered noise + modulated hum + rare clicks
      (local.set $r (call $rand_f32))
      (local.set $lp_noise
        (f32.add (f32.mul (f32.const 0.82) (local.get $lp_noise)) (f32.mul (f32.const 0.18) (local.get $r))))
      (local.set $noise
        (f32.add
          (f32.mul
            (f32.add (f32.const 0.14)
              (f32.mul (f32.const 0.08) (call $sin_f32 (f32.mul (local.get $t) (f32.const 7.3)))))
            (f32.add (local.get $lp_noise) (f32.mul (f32.const 0.35) (local.get $r))))
          (f32.mul (f32.const 0.06) (call $sin_f32 (f32.mul (local.get $t) (f32.const 1130.97)))))) ;; 180 Hz fan hum

      ;; Occasional keyboard/transient click every 517 samples
      (i32.eqz (i32.rem_u (local.get $n) (i32.const 517)))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $noise (f32.add (local.get $noise) (f32.mul (f32.const 0.35) (local.get $r))))
        )
      )

      (f32.store
        (i32.add (global.get $AUDIO_IN) (i32.shl (local.get $n) (i32.const 2)))
        (f32.add (local.get $voice) (local.get $noise)))

      (local.set $n (i32.add (local.get $n) (i32.const 1)))
      (i32.lt_u (local.get $n) (i32.const 16384))
      (@metadata.code.branch_hint "\01")
      (br_if $l_samp)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place 256-Point Radix-2 Cooley-Tukey FFT / IFFT
  ;; inverse=0 -> forward FFT; inverse=1 -> inverse FFT (scaled by 1/256)
  ;; --------------------------------------------------------------------------
  (func $fft256 (param $re_base i32) (param $im_base i32) (param $inverse i32)
    (local $i i32)
    (local $j i32)
    (local $tmp f32)
    (local $len i32)
    (local $half i32)
    (local $step i32)
    (local $start i32)
    (local $k i32)
    (local $tw_idx i32)
    (local $wr f32)
    (local $wi f32)
    (local $u_off i32)
    (local $v_off i32)
    (local $ur f32)
    (local $ui f32)
    (local $vr f32)
    (local $vi f32)
    (local $tr f32)
    (local $ti f32)

    ;; Step 1: Bit-reversal permutation
    (local.set $i (i32.const 0))
    (loop $l_perm
      (local.set $j (i32.load (i32.add (global.get $BITREV_TBL) (i32.shl (local.get $i) (i32.const 2)))))
      (i32.lt_u (local.get $i) (local.get $j))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $u_off (i32.shl (local.get $i) (i32.const 2)))
          (local.set $v_off (i32.shl (local.get $j) (i32.const 2)))
          (local.set $tmp (f32.load (i32.add (local.get $re_base) (local.get $u_off))))
          (f32.store (i32.add (local.get $re_base) (local.get $u_off))
                     (f32.load (i32.add (local.get $re_base) (local.get $v_off))))
          (f32.store (i32.add (local.get $re_base) (local.get $v_off)) (local.get $tmp))

          (local.set $tmp (f32.load (i32.add (local.get $im_base) (local.get $u_off))))
          (f32.store (i32.add (local.get $im_base) (local.get $u_off))
                     (f32.load (i32.add (local.get $im_base) (local.get $v_off))))
          (f32.store (i32.add (local.get $im_base) (local.get $v_off)) (local.get $tmp))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $l_perm)
    )

    ;; Step 2: 8 radix-2 butterfly stages (len = 2, 4, ..., 256)
    (local.set $len (i32.const 2))
    (local.set $step (i32.const 128))
    (loop $l_stage
      (local.set $half (i32.shr_u (local.get $len) (i32.const 1)))
      (local.set $start (i32.const 0))
      (loop $l_group
        (local.set $k (i32.const 0))
        (local.set $tw_idx (i32.const 0))
        (loop $l_bfly
          (local.set $wr (f32.load (i32.add (global.get $TWID_COS) (i32.shl (local.get $tw_idx) (i32.const 2)))))
          (local.set $wi (f32.load (i32.add (global.get $TWID_SIN) (i32.shl (local.get $tw_idx) (i32.const 2)))))
          (local.get $inverse)
          (@metadata.code.branch_hint "\00")
          (if
            (then
              (local.set $wi (f32.neg (local.get $wi)))
            )
          )

          (local.set $u_off (i32.shl (i32.add (local.get $start) (local.get $k)) (i32.const 2)))
          (local.set $v_off (i32.shl (i32.add (i32.add (local.get $start) (local.get $k)) (local.get $half)) (i32.const 2)))

          (local.set $ur (f32.load (i32.add (local.get $re_base) (local.get $u_off))))
          (local.set $ui (f32.load (i32.add (local.get $im_base) (local.get $u_off))))
          (local.set $vr (f32.load (i32.add (local.get $re_base) (local.get $v_off))))
          (local.set $vi (f32.load (i32.add (local.get $im_base) (local.get $v_off))))

          (local.set $tr (f32.sub (f32.mul (local.get $wr) (local.get $vr)) (f32.mul (local.get $wi) (local.get $vi))))
          (local.set $ti (f32.add (f32.mul (local.get $wr) (local.get $vi)) (f32.mul (local.get $wi) (local.get $vr))))

          (f32.store (i32.add (local.get $re_base) (local.get $u_off)) (f32.add (local.get $ur) (local.get $tr)))
          (f32.store (i32.add (local.get $im_base) (local.get $u_off)) (f32.add (local.get $ui) (local.get $ti)))
          (f32.store (i32.add (local.get $re_base) (local.get $v_off)) (f32.sub (local.get $ur) (local.get $tr)))
          (f32.store (i32.add (local.get $im_base) (local.get $v_off)) (f32.sub (local.get $ui) (local.get $ti)))

          (local.set $tw_idx (i32.add (local.get $tw_idx) (local.get $step)))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (i32.lt_u (local.get $k) (local.get $half))
          (@metadata.code.branch_hint "\01")
          (br_if $l_bfly)
        )
        (local.set $start (i32.add (local.get $start) (local.get $len)))
        (i32.lt_u (local.get $start) (i32.const 256))
        (@metadata.code.branch_hint "\01")
        (br_if $l_group)
      )
      (local.set $len (i32.shl (local.get $len) (i32.const 1)))
      (local.set $step (i32.shr_u (local.get $step) (i32.const 1)))
      (i32.le_u (local.get $len) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $l_stage)
    )

    ;; Step 3: Scale by 1/256 on inverse FFT using SIMD
    (local.get $inverse)
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (local.set $i (i32.const 0))
        (loop $l_scale
          (v128.store
            (i32.add (local.get $re_base) (local.get $i))
            (f32x4.mul
              (v128.load (i32.add (local.get $re_base) (local.get $i)))
              (f32x4.splat (f32.const 0.00390625))))
          (v128.store
            (i32.add (local.get $im_base) (local.get $i))
            (f32x4.mul
              (v128.load (i32.add (local.get $im_base) (local.get $i)))
              (f32x4.splat (f32.const 0.00390625))))
          (local.set $i (i32.add (local.get $i) (i32.const 16)))
          (i32.lt_u (local.get $i) (i32.const 1024))
          (@metadata.code.branch_hint "\01")
          (br_if $l_scale)
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Quantize f32 Activation Vector -> u7 [0, 127] using Wasm 3.0 Relaxed SIMD
  ;;   q[i] = clamp(trunc(x[i] * 31.5 + 64.0), 0, 127)
  ;; Guarantees every byte has bit-7 = 0 so i32x4.relaxed_dot_i8x16_i7x16_add_s
  ;; is 100% bit-exact across all Wasm engines and CPU architectures.
  ;; --------------------------------------------------------------------------
  (func $quantize_u7 (param $src_f32 i32) (param $dst_u7 i32) (param $len_pad i32)
    (local $i i32)
    (local $v0 v128)
    (local $v1 v128)
    (local $v2 v128)
    (local $v3 v128)
    (local $q0 v128)
    (local $q1 v128)
    (local $q2 v128)
    (local $q3 v128)
    (local $p01 v128)
    (local $p23 v128)
    (local $packed v128)
    (local $zero_f v128)
    (local $max_f v128)
    (local $scale_f v128)
    (local $off_f v128)
    (local $mask v128)

    (local.set $zero_f (f32x4.splat (f32.const 0.0)))
    (local.set $max_f (f32x4.splat (f32.const 127.0)))
    (local.set $scale_f (f32x4.splat (f32.const 31.5)))
    (local.set $off_f (f32x4.splat (f32.const 64.0)))

    (local.set $i (i32.const 0))
    (loop $l_q
      ;; Load 16 floats (4 x f32x4), scale + bias + clamp strictly to [0, 127]
      (local.set $v0 (f32x4.add (f32x4.mul (v128.load (i32.add (local.get $src_f32) (i32.shl (local.get $i) (i32.const 2)))) (local.get $scale_f)) (local.get $off_f)))
      (local.set $v0 (f32x4.min (f32x4.max (local.get $v0) (local.get $zero_f)) (local.get $max_f)))
      (local.set $q0 (i32x4.relaxed_trunc_f32x4_s (local.get $v0)))

      (local.set $v1 (f32x4.add (f32x4.mul (v128.load (i32.add (local.get $src_f32) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 16)))) (local.get $scale_f)) (local.get $off_f)))
      (local.set $v1 (f32x4.min (f32x4.max (local.get $v1) (local.get $zero_f)) (local.get $max_f)))
      (local.set $q1 (i32x4.relaxed_trunc_f32x4_s (local.get $v1)))

      (local.set $v2 (f32x4.add (f32x4.mul (v128.load (i32.add (local.get $src_f32) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 32)))) (local.get $scale_f)) (local.get $off_f)))
      (local.set $v2 (f32x4.min (f32x4.max (local.get $v2) (local.get $zero_f)) (local.get $max_f)))
      (local.set $q2 (i32x4.relaxed_trunc_f32x4_s (local.get $v2)))

      (local.set $v3 (f32x4.add (f32x4.mul (v128.load (i32.add (local.get $src_f32) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 48)))) (local.get $scale_f)) (local.get $off_f)))
      (local.set $v3 (f32x4.min (f32x4.max (local.get $v3) (local.get $zero_f)) (local.get $max_f)))
      (local.set $q3 (i32x4.relaxed_trunc_f32x4_s (local.get $v3)))

      ;; Narrow 4 x i32x4 -> 1 x i8x16 and guard [0, 127] with relaxed_laneselect
      (local.set $p01 (i16x8.narrow_i32x4_s (local.get $q0) (local.get $q1)))
      (local.set $p23 (i16x8.narrow_i32x4_s (local.get $q2) (local.get $q3)))
      (local.set $packed (i8x16.narrow_i16x8_s (local.get $p01) (local.get $p23)))

      (local.set $mask (i8x16.ge_s (local.get $packed) (i8x16.splat (i32.const 0))))
      (local.set $packed (i8x16.relaxed_laneselect (local.get $packed) (i8x16.splat (i32.const 0)) (local.get $mask)))

      (v128.store (i32.add (local.get $dst_u7) (local.get $i)) (local.get $packed))

      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (i32.lt_u (local.get $i) (local.get $len_pad))
      (@metadata.code.branch_hint "\01")
      (br_if $l_q)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Quantized int8 x u7 Matrix-Vector Product using Wasm 3.0 Relaxed Dot
  ;;   out[r] = (sum_j W[r, j] * q[j] - 64 * row_sum[r]) * scale + bias[r]
  ;; Processes 16 weights per relaxed dot instruction across 4 rows unrolled.
  ;; --------------------------------------------------------------------------
  (func $gemv_q8_u7
    (param $w_addr i32) (param $b_addr i32) (param $s_addr i32)
    (param $x_q i32) (param $out_f32 i32)
    (param $rows i32) (param $cols_pad i32) (param $scale f32)
    (local $r i32)
    (local $c i32)
    (local $rp0 i32)
    (local $rp1 i32)
    (local $rp2 i32)
    (local $rp3 i32)
    (local $acc0 v128)
    (local $acc1 v128)
    (local $acc2 v128)
    (local $acc3 v128)
    (local $qv v128)
    (local $dot i32)
    (local $rsum i32)

    ;; 4-row unrolled outer loop (all layer row counts are multiples of 4)
    (local.set $r (i32.const 0))
    (loop $l_row
      (local.set $rp0 (i32.add (local.get $w_addr) (i32.mul (local.get $r) (local.get $cols_pad))))
      (local.set $rp1 (i32.add (local.get $rp0) (local.get $cols_pad)))
      (local.set $rp2 (i32.add (local.get $rp1) (local.get $cols_pad)))
      (local.set $rp3 (i32.add (local.get $rp2) (local.get $cols_pad)))

      (local.set $acc0 (i32x4.splat (i32.const 0)))
      (local.set $acc1 (i32x4.splat (i32.const 0)))
      (local.set $acc2 (i32x4.splat (i32.const 0)))
      (local.set $acc3 (i32x4.splat (i32.const 0)))

      (local.set $c (i32.const 0))
      (loop $l_col
        (local.set $qv (v128.load (i32.add (local.get $x_q) (local.get $c))))
        (local.set $acc0
          (i32x4.relaxed_dot_i8x16_i7x16_add_s
            (v128.load (i32.add (local.get $rp0) (local.get $c)))
            (local.get $qv)
            (local.get $acc0)))
        (local.set $acc1
          (i32x4.relaxed_dot_i8x16_i7x16_add_s
            (v128.load (i32.add (local.get $rp1) (local.get $c)))
            (local.get $qv)
            (local.get $acc1)))
        (local.set $acc2
          (i32x4.relaxed_dot_i8x16_i7x16_add_s
            (v128.load (i32.add (local.get $rp2) (local.get $c)))
            (local.get $qv)
            (local.get $acc2)))
        (local.set $acc3
          (i32x4.relaxed_dot_i8x16_i7x16_add_s
            (v128.load (i32.add (local.get $rp3) (local.get $c)))
            (local.get $qv)
            (local.get $acc3)))

        (local.set $c (i32.add (local.get $c) (i32.const 16)))
        (i32.lt_u (local.get $c) (local.get $cols_pad))
        (@metadata.code.branch_hint "\01")
        (br_if $l_col)
      )

      ;; Horizontal reduce + zero-point offset + bias for row r+0
      (local.set $dot
        (i32.add
          (i32.add (i32x4.extract_lane 0 (local.get $acc0)) (i32x4.extract_lane 1 (local.get $acc0)))
          (i32.add (i32x4.extract_lane 2 (local.get $acc0)) (i32x4.extract_lane 3 (local.get $acc0)))))
      (local.set $rsum (i32.load (i32.add (local.get $s_addr) (i32.shl (local.get $r) (i32.const 2)))))
      (f32.store
        (i32.add (local.get $out_f32) (i32.shl (local.get $r) (i32.const 2)))
        (f32.add
          (f32.mul (f32.convert_i32_s (i32.sub (local.get $dot) (i32.shl (local.get $rsum) (i32.const 6)))) (local.get $scale))
          (f32.load (i32.add (local.get $b_addr) (i32.shl (local.get $r) (i32.const 2))))))

      ;; Row r+1
      (local.set $dot
        (i32.add
          (i32.add (i32x4.extract_lane 0 (local.get $acc1)) (i32x4.extract_lane 1 (local.get $acc1)))
          (i32.add (i32x4.extract_lane 2 (local.get $acc1)) (i32x4.extract_lane 3 (local.get $acc1)))))
      (local.set $rsum (i32.load (i32.add (local.get $s_addr) (i32.shl (i32.add (local.get $r) (i32.const 1)) (i32.const 2)))))
      (f32.store
        (i32.add (local.get $out_f32) (i32.shl (i32.add (local.get $r) (i32.const 1)) (i32.const 2)))
        (f32.add
          (f32.mul (f32.convert_i32_s (i32.sub (local.get $dot) (i32.shl (local.get $rsum) (i32.const 6)))) (local.get $scale))
          (f32.load (i32.add (local.get $b_addr) (i32.shl (i32.add (local.get $r) (i32.const 1)) (i32.const 2))))))

      ;; Row r+2
      (local.set $dot
        (i32.add
          (i32.add (i32x4.extract_lane 0 (local.get $acc2)) (i32x4.extract_lane 1 (local.get $acc2)))
          (i32.add (i32x4.extract_lane 2 (local.get $acc2)) (i32x4.extract_lane 3 (local.get $acc2)))))
      (local.set $rsum (i32.load (i32.add (local.get $s_addr) (i32.shl (i32.add (local.get $r) (i32.const 2)) (i32.const 2)))))
      (f32.store
        (i32.add (local.get $out_f32) (i32.shl (i32.add (local.get $r) (i32.const 2)) (i32.const 2)))
        (f32.add
          (f32.mul (f32.convert_i32_s (i32.sub (local.get $dot) (i32.shl (local.get $rsum) (i32.const 6)))) (local.get $scale))
          (f32.load (i32.add (local.get $b_addr) (i32.shl (i32.add (local.get $r) (i32.const 2)) (i32.const 2))))))

      ;; Row r+3
      (local.set $dot
        (i32.add
          (i32.add (i32x4.extract_lane 0 (local.get $acc3)) (i32x4.extract_lane 1 (local.get $acc3)))
          (i32.add (i32x4.extract_lane 2 (local.get $acc3)) (i32x4.extract_lane 3 (local.get $acc3)))))
      (local.set $rsum (i32.load (i32.add (local.get $s_addr) (i32.shl (i32.add (local.get $r) (i32.const 3)) (i32.const 2)))))
      (f32.store
        (i32.add (local.get $out_f32) (i32.shl (i32.add (local.get $r) (i32.const 3)) (i32.const 2)))
        (f32.add
          (f32.mul (f32.convert_i32_s (i32.sub (local.get $dot) (i32.shl (local.get $rsum) (i32.const 6)))) (local.get $scale))
          (f32.load (i32.add (local.get $b_addr) (i32.shl (i32.add (local.get $r) (i32.const 3)) (i32.const 2))))))

      (local.set $r (i32.add (local.get $r) (i32.const 4)))
      (i32.lt_u (local.get $r) (local.get $rows))
      (@metadata.code.branch_hint "\01")
      (br_if $l_row)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Quantized Recurrent GRU Layer Step
  ;;   z = sigmoid(W_z x + U_z h + b_z)
  ;;   r = sigmoid(W_r x + U_r h + b_r)
  ;;   c = tanh(W_c x + U_c (r * h) + b_c)
  ;;   h_new = z * h + (1 - z) * c
  ;; --------------------------------------------------------------------------
  (func $gru_step
    (param $x_f32 i32) (param $h_f32 i32)
    (param $w_in i32) (param $b_in i32) (param $s_in i32)
    (param $w_rec i32) (param $b_rec i32) (param $s_rec i32)
    (param $units i32) (param $in_pad i32) (param $h_pad i32)
    (param $in_scale f32) (param $rec_scale f32)
    (local $i i32)
    (local $u2 i32)
    (local $u3 i32)
    (local $off i32)
    (local $z f32)
    (local $r f32)
    (local $h f32)
    (local $cand f32)

    (local.set $u2 (i32.shl (local.get $units) (i32.const 1)))
    (local.set $u3 (i32.mul (local.get $units) (i32.const 3)))

    ;; 1. Quantize x -> Q_BUF_A and h -> Q_BUF_B
    (call $quantize_u7 (local.get $x_f32) (global.get $Q_BUF_A) (local.get $in_pad))
    (call $quantize_u7 (local.get $h_f32) (global.get $Q_BUF_B) (local.get $h_pad))

    ;; 2. Input projection for all 3 gates [z, r, c] -> GRU_IN_PROJ
    (call $gemv_q8_u7
      (local.get $w_in) (local.get $b_in) (local.get $s_in)
      (global.get $Q_BUF_A) (global.get $GRU_IN_PROJ)
      (local.get $u3) (local.get $in_pad) (local.get $in_scale))

    ;; 3. Recurrent projection for gates [z, r] -> GRU_REC_PROJ[0..2*units)
    (call $gemv_q8_u7
      (local.get $w_rec) (local.get $b_rec) (local.get $s_rec)
      (global.get $Q_BUF_B) (global.get $GRU_REC_PROJ)
      (local.get $u2) (local.get $h_pad) (local.get $rec_scale))

    ;; 4. Compute z, r, and reset-gated state rh = r * h
    (local.set $i (i32.const 0))
    (loop $l_zr
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (local.set $z
        (call $sigmoid_f32
          (f32.add
            (f32.load (i32.add (global.get $GRU_IN_PROJ) (local.get $off)))
            (f32.load (i32.add (global.get $GRU_REC_PROJ) (local.get $off))))))
      (local.set $r
        (call $sigmoid_f32
          (f32.add
            (f32.load (i32.add (global.get $GRU_IN_PROJ) (i32.shl (i32.add (local.get $units) (local.get $i)) (i32.const 2))))
            (f32.load (i32.add (global.get $GRU_REC_PROJ) (i32.shl (i32.add (local.get $units) (local.get $i)) (i32.const 2)))))))
      (local.set $h (f32.load (i32.add (local.get $h_f32) (local.get $off))))
      (f32.store (i32.add (global.get $GRU_GATE_Z) (local.get $off)) (local.get $z))
      (f32.store (i32.add (global.get $GRU_GATE_R) (local.get $off)) (local.get $r))
      (f32.store (i32.add (global.get $GRU_RH) (local.get $off)) (f32.mul (local.get $r) (local.get $h)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (local.get $units))
      (@metadata.code.branch_hint "\01")
      (br_if $l_zr)
    )

    ;; Zero-pad GRU_RH from units..h_pad
    (loop $l_zpad
      (i32.lt_u (local.get $i) (local.get $h_pad))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (f32.store (i32.add (global.get $GRU_RH) (i32.shl (local.get $i) (i32.const 2))) (f32.const 0.0))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $l_zpad)
        )
      )
    )

    ;; 5. Quantize rh -> Q_BUF_B, compute recurrent candidate projection
    (call $quantize_u7 (global.get $GRU_RH) (global.get $Q_BUF_B) (local.get $h_pad))
    (call $gemv_q8_u7
      (i32.add (local.get $w_rec) (i32.mul (local.get $u2) (local.get $h_pad)))
      (i32.add (local.get $b_rec) (i32.shl (local.get $u2) (i32.const 2)))
      (i32.add (local.get $s_rec) (i32.shl (local.get $u2) (i32.const 2)))
      (global.get $Q_BUF_B)
      (i32.add (global.get $GRU_REC_PROJ) (i32.shl (local.get $u2) (i32.const 2)))
      (local.get $units) (local.get $h_pad) (local.get $rec_scale))

    ;; 6. Candidate tanh + convex hidden state update
    (local.set $i (i32.const 0))
    (loop $l_upd
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (local.set $cand
        (call $tanh_f32
          (f32.add
            (f32.load (i32.add (global.get $GRU_IN_PROJ) (i32.shl (i32.add (local.get $u2) (local.get $i)) (i32.const 2))))
            (f32.load (i32.add (global.get $GRU_REC_PROJ) (i32.shl (i32.add (local.get $u2) (local.get $i)) (i32.const 2)))))))
      (local.set $z (f32.load (i32.add (global.get $GRU_GATE_Z) (local.get $off))))
      (local.set $h (f32.load (i32.add (local.get $h_f32) (local.get $off))))
      (f32.store
        (i32.add (local.get $h_f32) (local.get $off))
        (f32.add (f32.mul (local.get $z) (local.get $h)) (f32.mul (f32.sub (f32.const 1.0) (local.get $z)) (local.get $cand))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (local.get $units))
      (@metadata.code.branch_hint "\01")
      (br_if $l_upd)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Autocorrelation Pitch Estimator over Pitch Ring Buffer
  ;; Searches lag T in [48..144] (111 Hz .. 333 Hz at 16 kHz)
  ;; --------------------------------------------------------------------------
  (func $estimate_pitch_lag (result i32)
    (local $lag i32)
    (local $best_lag i32)
    (local $best_corr f32)
    (local $corr f32)
    (local $e0 f32)
    (local $e1 f32)
    (local $i i32)
    (local $p_now i32)
    (local $p_del i32)
    (local $a f32)
    (local $b f32)
    (local $norm f32)
    (local $ring_end i32)

    (local.set $best_lag (i32.const 96))
    (local.set $best_corr (f32.const -1.0))
    (local.set $ring_end (global.get $pitch_pos))

    ;; Step by 2 samples for fast coarse search across 48..144
    (local.set $lag (i32.const 48))
    (loop $l_lag
      (local.set $corr (f32.const 0.0))
      (local.set $e0 (f32.const 1.0e-5))
      (local.set $e1 (f32.const 1.0e-5))
      (local.set $i (i32.const 0))
      (loop $l_dot
        (local.set $p_now (i32.and (i32.sub (local.get $ring_end) (i32.add (local.get $i) (i32.const 1))) (i32.const 511)))
        (local.set $p_del (i32.and (i32.sub (local.get $p_now) (local.get $lag)) (i32.const 511)))
        (local.set $a (f32.load (i32.add (global.get $PITCH_RING) (i32.shl (local.get $p_now) (i32.const 2)))))
        (local.set $b (f32.load (i32.add (global.get $PITCH_RING) (i32.shl (local.get $p_del) (i32.const 2)))))
        (local.set $corr (f32.add (local.get $corr) (f32.mul (local.get $a) (local.get $b))))
        (local.set $e0 (f32.add (local.get $e0) (f32.mul (local.get $a) (local.get $a))))
        (local.set $e1 (f32.add (local.get $e1) (f32.mul (local.get $b) (local.get $b))))
        (local.set $i (i32.add (local.get $i) (i32.const 2)))
        (i32.lt_u (local.get $i) (i32.const 128))
        (@metadata.code.branch_hint "\01")
        (br_if $l_dot)
      )
      (local.set $norm (f32.div (local.get $corr) (f32.sqrt (f32.mul (local.get $e0) (local.get $e1)))))
      (f32.gt (local.get $norm) (local.get $best_corr))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $best_corr (local.get $norm))
          (local.set $best_lag (local.get $lag))
        )
      )
      (local.set $lag (i32.add (local.get $lag) (i32.const 2)))
      (i32.le_u (local.get $lag) (i32.const 144))
      (@metadata.code.branch_hint "\01")
      (br_if $l_lag)
    )
    (local.get $best_lag)
  )

  ;; --------------------------------------------------------------------------
  ;; Compute 22 Bark/ERB Triangular Band Energies (Ex, Ep, Exp)
  ;; --------------------------------------------------------------------------
  (func $compute_bark_bands
    (local $b i32)
    (local $bin0 i32)
    (local $bin1 i32)
    (local $j i32)
    (local $span i32)
    (local $frac f32)
    (local $xr f32)
    (local $xi f32)
    (local $pr f32)
    (local $pi f32)
    (local $ex f32)
    (local $ep f32)
    (local $xp f32)
    (local $off i32)
    (local $boff i32)

    ;; Zero band accumulators
    (local.set $b (i32.const 0))
    (loop $l_z
      (local.set $boff (i32.shl (local.get $b) (i32.const 2)))
      (f32.store (i32.add (global.get $EX_BAND) (local.get $boff)) (f32.const 1.0e-7))
      (f32.store (i32.add (global.get $EP_BAND) (local.get $boff)) (f32.const 1.0e-7))
      (f32.store (i32.add (global.get $EXP_BAND) (local.get $boff)) (f32.const 0.0))
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_z)
    )

    ;; Triangular band-overlap energy integration across 21 inter-band intervals
    (local.set $b (i32.const 0))
    (loop $l_band
      (local.set $bin0 (i32.load (i32.add (global.get $BAND_BINS) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $bin1 (i32.load (i32.add (global.get $BAND_BINS) (i32.shl (i32.add (local.get $b) (i32.const 1)) (i32.const 2)))))
      (local.set $span (i32.sub (local.get $bin1) (local.get $bin0)))
      (local.set $j (i32.const 0))
      (loop $l_bin
        (local.set $frac (f32.div (f32.convert_i32_u (local.get $j)) (f32.convert_i32_u (local.get $span))))
        (local.set $off (i32.shl (i32.add (local.get $bin0) (local.get $j)) (i32.const 2)))
        (local.set $xr (f32.load (i32.add (global.get $FFT_RE) (local.get $off))))
        (local.set $xi (f32.load (i32.add (global.get $FFT_IM) (local.get $off))))
        (local.set $pr (f32.load (i32.add (global.get $PITCH_RE) (local.get $off))))
        (local.set $pi (f32.load (i32.add (global.get $PITCH_IM) (local.get $off))))

        (local.set $ex (f32.add (f32.mul (local.get $xr) (local.get $xr)) (f32.mul (local.get $xi) (local.get $xi))))
        (local.set $ep (f32.add (f32.mul (local.get $pr) (local.get $pr)) (f32.mul (local.get $pi) (local.get $pi))))
        (local.set $xp (f32.add (f32.mul (local.get $xr) (local.get $pr)) (f32.mul (local.get $xi) (local.get $pi))))

        ;; Lower triangle contribution to band b
        (local.set $boff (i32.shl (local.get $b) (i32.const 2)))
        (f32.store (i32.add (global.get $EX_BAND) (local.get $boff))
          (f32.add (f32.load (i32.add (global.get $EX_BAND) (local.get $boff))) (f32.mul (f32.sub (f32.const 1.0) (local.get $frac)) (local.get $ex))))
        (f32.store (i32.add (global.get $EP_BAND) (local.get $boff))
          (f32.add (f32.load (i32.add (global.get $EP_BAND) (local.get $boff))) (f32.mul (f32.sub (f32.const 1.0) (local.get $frac)) (local.get $ep))))
        (f32.store (i32.add (global.get $EXP_BAND) (local.get $boff))
          (f32.add (f32.load (i32.add (global.get $EXP_BAND) (local.get $boff))) (f32.mul (f32.sub (f32.const 1.0) (local.get $frac)) (local.get $xp))))

        ;; Upper triangle contribution to band b+1 (when b < 21)
        (i32.lt_u (local.get $b) (i32.const 21))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $boff (i32.shl (i32.add (local.get $b) (i32.const 1)) (i32.const 2)))
            (f32.store (i32.add (global.get $EX_BAND) (local.get $boff))
              (f32.add (f32.load (i32.add (global.get $EX_BAND) (local.get $boff))) (f32.mul (local.get $frac) (local.get $ex))))
            (f32.store (i32.add (global.get $EP_BAND) (local.get $boff))
              (f32.add (f32.load (i32.add (global.get $EP_BAND) (local.get $boff))) (f32.mul (local.get $frac) (local.get $ep))))
            (f32.store (i32.add (global.get $EXP_BAND) (local.get $boff))
              (f32.add (f32.load (i32.add (global.get $EXP_BAND) (local.get $boff))) (f32.mul (local.get $frac) (local.get $xp))))
          )
        )

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (i32.lt_u (local.get $j) (local.get $span))
        (@metadata.code.branch_hint "\01")
        (br_if $l_bin)
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_band)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Extract 42 RNNoise Acoustic Features into FEAT_F32[0..41] (zero-padded 48)
  ;;   [0..21]:  22 Bark log-energies (normalized & noise-floor contrasted)
  ;;   [22..27]: 6 DCT-II cepstral coefficients c0..c5
  ;;   [28..33]: 6 first-order temporal deltas (c(t) - c(t-1))
  ;;   [34..39]: 6 second-order temporal deltas (c(t) - 2*c(t-1) + c(t-2))
  ;;   [40]:     Normalized pitch period feature
  ;;   [41]:     Low-band pitch coherence / non-stationarity metric
  ;; --------------------------------------------------------------------------
  (func $extract_features (param $pitch_lag i32)
    (local $b i32)
    (local $k i32)
    (local $ly f32)
    (local $nf f32)
    (local $sum f32)
    (local $c_now f32)
    (local $c_m1 f32)
    (local $c_m2 f32)
    (local $idx0 i32)
    (local $idx1 i32)
    (local $idx2 i32)
    (local $coh f32)
    (local $ex f32)
    (local $ep f32)
    (local $xp f32)

    ;; Log energies & adaptive minimum-tracking noise floor
    (local.set $b (i32.const 0))
    (loop $l_ly
      (local.set $ex (f32.load (i32.add (global.get $EX_BAND) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $ly (f32.mul (call $log_f32 (f32.add (local.get $ex) (f32.const 1.0e-4))) (f32.const 0.25)))
      (f32.store (i32.add (global.get $LY_BAND) (i32.shl (local.get $b) (i32.const 2))) (local.get $ly))

      ;; Asymmetric noise floor tracker (fast downward, slow upward)
      (local.set $nf (f32.load (i32.add (global.get $NOISE_FLOOR) (i32.shl (local.get $b) (i32.const 2)))))
      (f32.lt (local.get $ly) (local.get $nf))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $nf (f32.add (f32.mul (f32.const 0.85) (local.get $nf)) (f32.mul (f32.const 0.15) (local.get $ly))))
        )
        (else
          (local.set $nf (f32.add (f32.mul (f32.const 0.985) (local.get $nf)) (f32.mul (f32.const 0.015) (local.get $ly))))
        )
      )
      (f32.store (i32.add (global.get $NOISE_FLOOR) (i32.shl (local.get $b) (i32.const 2))) (local.get $nf))

      ;; Feature [b] = clamped SNR-normalized log energy
      (f32.store
        (i32.add (global.get $FEAT_F32) (i32.shl (local.get $b) (i32.const 2)))
        (f32.min (f32.max (f32.sub (local.get $ly) (local.get $nf)) (f32.const -2.0)) (f32.const 2.0)))

      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_ly)
    )

    ;; 6-band DCT-II cepstrum + temporal deltas
    (local.set $idx0 (global.get $cep_idx))
    (local.set $idx1 (i32.and (i32.sub (local.get $idx0) (i32.const 1)) (i32.const 7)))
    (local.set $idx2 (i32.and (i32.sub (local.get $idx0) (i32.const 2)) (i32.const 7)))

    (local.set $k (i32.const 0))
    (loop $l_cep
      (local.set $sum (f32.const 0.0))
      (local.set $b (i32.const 0))
      (loop $l_cdot
        (local.set $sum
          (f32.add
            (local.get $sum)
            (f32.mul
              (f32.load (i32.add (global.get $DCT_MAT) (i32.shl (i32.add (i32.mul (local.get $k) (i32.const 22)) (local.get $b)) (i32.const 2))))
              (f32.load (i32.add (global.get $LY_BAND) (i32.shl (local.get $b) (i32.const 2)))))))
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (i32.lt_u (local.get $b) (i32.const 22))
        (@metadata.code.branch_hint "\01")
        (br_if $l_cdot)
      )
      (local.set $c_now (f32.min (f32.max (local.get $sum) (f32.const -2.0)) (f32.const 2.0)))
      (f32.store
        (i32.add (global.get $CEP_HIST) (i32.shl (i32.add (i32.mul (local.get $idx0) (i32.const 6)) (local.get $k)) (i32.const 2)))
        (local.get $c_now))

      (local.set $c_m1 (f32.load (i32.add (global.get $CEP_HIST) (i32.shl (i32.add (i32.mul (local.get $idx1) (i32.const 6)) (local.get $k)) (i32.const 2)))))
      (local.set $c_m2 (f32.load (i32.add (global.get $CEP_HIST) (i32.shl (i32.add (i32.mul (local.get $idx2) (i32.const 6)) (local.get $k)) (i32.const 2)))))

      ;; Store cepstrum, delta, delta-delta into FEAT_F32[22..39]
      (f32.store (i32.add (global.get $FEAT_F32) (i32.shl (i32.add (i32.const 22) (local.get $k)) (i32.const 2))) (local.get $c_now))
      (f32.store (i32.add (global.get $FEAT_F32) (i32.shl (i32.add (i32.const 28) (local.get $k)) (i32.const 2)))
        (f32.sub (local.get $c_now) (local.get $c_m1)))
      (f32.store (i32.add (global.get $FEAT_F32) (i32.shl (i32.add (i32.const 34) (local.get $k)) (i32.const 2)))
        (f32.add (f32.sub (local.get $c_now) (f32.mul (f32.const 2.0) (local.get $c_m1))) (local.get $c_m2)))

      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (i32.const 6))
      (@metadata.code.branch_hint "\01")
      (br_if $l_cep)
    )
    (global.set $cep_idx (i32.and (i32.add (local.get $idx0) (i32.const 1)) (i32.const 7)))

    ;; Pitch period feature [40]
    (f32.store (i32.add (global.get $FEAT_F32) (i32.const 160))
      (f32.mul (f32.sub (f32.convert_i32_u (local.get $pitch_lag)) (f32.const 96.0)) (f32.const 0.02)))

    ;; Mean low-band pitch coherence [41]
    (local.set $coh (f32.const 0.0))
    (local.set $b (i32.const 0))
    (loop $l_coh
      (local.set $ex (f32.load (i32.add (global.get $EX_BAND) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $ep (f32.load (i32.add (global.get $EP_BAND) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $xp (f32.load (i32.add (global.get $EXP_BAND) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $coh
        (f32.add (local.get $coh)
          (f32.div (local.get $xp) (f32.add (f32.sqrt (f32.mul (local.get $ex) (local.get $ep))) (f32.const 1.0e-5)))))
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 6))
      (@metadata.code.branch_hint "\01")
      (br_if $l_coh)
    )
    (f32.store (i32.add (global.get $FEAT_F32) (i32.const 164)) (f32.mul (local.get $coh) (f32.const 0.16666667)))

    ;; Zero-pad FEAT_F32[42..47]
    (local.set $b (i32.const 42))
    (loop $l_fpad
      (f32.store (i32.add (global.get $FEAT_F32) (i32.shl (local.get $b) (i32.const 2))) (f32.const 0.0))
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 48))
      (@metadata.code.branch_hint "\01")
      (br_if $l_fpad)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Full RNNoise 3-GRU Neural Inference Pass
  ;; Returns VAD probability in [0, 1] and fills GAIN_BAND[0..21]
  ;; --------------------------------------------------------------------------
  (func $run_rnnoise_gru (result f32)
    (local $i i32)
    (local $vad_logit f32)
    (local $vad_prob f32)
    (local $g f32)
    (local $gp f32)
    (local $snr f32)
    (local $g_post f32)
    (local $v_g v128)
    (local $v_floor v128)
    (local $v_mask v128)

    ;; Stage 1: Input Dense Layer (42 -> 24, tanh)
    (call $quantize_u7 (global.get $FEAT_F32) (global.get $Q_BUF_A) (i32.const 48))
    (call $gemv_q8_u7
      (global.get $W_DENSE_IN) (global.get $B_DENSE_IN) (global.get $S_DENSE_IN)
      (global.get $Q_BUF_A) (global.get $DENSE_IN_OUT)
      (i32.const 24) (i32.const 48) (f32.const 0.00018))
    (local.set $i (i32.const 0))
    (loop $l_din
      (f32.store
        (i32.add (global.get $DENSE_IN_OUT) (i32.shl (local.get $i) (i32.const 2)))
        (call $tanh_f32 (f32.load (i32.add (global.get $DENSE_IN_OUT) (i32.shl (local.get $i) (i32.const 2))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 24))
      (@metadata.code.branch_hint "\01")
      (br_if $l_din)
    )

    ;; Stage 2: VAD GRU (24 -> 24)
    (call $gru_step
      (global.get $DENSE_IN_OUT) (global.get $VAD_H)
      (global.get $W_VAD_IN) (global.get $B_VAD_IN) (global.get $S_VAD_IN)
      (global.get $W_VAD_REC) (global.get $B_VAD_REC) (global.get $S_VAD_REC)
      (i32.const 24) (i32.const 32) (i32.const 32)
      (f32.const 0.00022) (f32.const 0.00022))

    ;; Compute VAD probability
    (local.set $vad_logit (f32.const 0.0))
    (local.set $i (i32.const 0))
    (loop $l_vad
      (local.set $vad_logit
        (f32.add (local.get $vad_logit)
          (f32.mul
            (f32.load (i32.add (global.get $VAD_H) (i32.shl (local.get $i) (i32.const 2))))
            (f32.load (i32.add (global.get $W_VAD_OUT) (i32.shl (local.get $i) (i32.const 2)))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 24))
      (@metadata.code.branch_hint "\01")
      (br_if $l_vad)
    )
    ;; Blend neural VAD with acoustic low-band SNR cue
    (local.set $snr
      (f32.add
        (f32.load (i32.add (global.get $FEAT_F32) (i32.const 8)))
        (f32.load (i32.add (global.get $FEAT_F32) (i32.const 16)))))
    (local.set $vad_prob (call $sigmoid_f32 (f32.add (local.get $vad_logit) (f32.mul (local.get $snr) (f32.const 0.85)))))
    (global.set $vad_ema (f32.add (f32.mul (f32.const 0.75) (global.get $vad_ema)) (f32.mul (f32.const 0.25) (local.get $vad_prob))))

    ;; Stage 3: Concatenate [dense_in(24), vad_h(24), feat(42)] -> NOISE_IN (90, pad 96)
    (memory.copy (global.get $NOISE_IN) (global.get $DENSE_IN_OUT) (i32.const 96))
    (memory.copy (i32.add (global.get $NOISE_IN) (i32.const 96)) (global.get $VAD_H) (i32.const 96))
    (memory.copy (i32.add (global.get $NOISE_IN) (i32.const 192)) (global.get $FEAT_F32) (i32.const 168))
    (memory.fill (i32.add (global.get $NOISE_IN) (i32.const 360)) (i32.const 0) (i32.const 24))

    ;; Noise GRU (90 -> 48)
    (call $gru_step
      (global.get $NOISE_IN) (global.get $NOISE_H)
      (global.get $W_NOISE_IN) (global.get $B_NOISE_IN) (global.get $S_NOISE_IN)
      (global.get $W_NOISE_REC) (global.get $B_NOISE_REC) (global.get $S_NOISE_REC)
      (i32.const 48) (i32.const 96) (i32.const 48)
      (f32.const 0.00014) (f32.const 0.00018))

    ;; Stage 4: Concatenate [vad_h(24), noise_h(48), feat(42)] -> DENOISE_IN (114, pad 128)
    (memory.copy (global.get $DENOISE_IN) (global.get $VAD_H) (i32.const 96))
    (memory.copy (i32.add (global.get $DENOISE_IN) (i32.const 96)) (global.get $NOISE_H) (i32.const 192))
    (memory.copy (i32.add (global.get $DENOISE_IN) (i32.const 288)) (global.get $FEAT_F32) (i32.const 168))
    (memory.fill (i32.add (global.get $DENOISE_IN) (i32.const 456)) (i32.const 0) (i32.const 56))

    ;; Denoise GRU (114 -> 64)
    (call $gru_step
      (global.get $DENOISE_IN) (global.get $DENOISE_H)
      (global.get $W_DENOISE_IN) (global.get $B_DENOISE_IN) (global.get $S_DENOISE_IN)
      (global.get $W_DENOISE_REC) (global.get $B_DENOISE_REC) (global.get $S_DENOISE_REC)
      (i32.const 64) (i32.const 128) (i32.const 64)
      (f32.const 0.00012) (f32.const 0.00016))

    ;; Stage 5: ERB Gain Dense Head (64 -> 22, sigmoid) + RNNoise Wiener Post-Filter
    (call $quantize_u7 (global.get $DENOISE_H) (global.get $Q_BUF_A) (i32.const 64))
    (call $gemv_q8_u7
      (global.get $W_GAIN_OUT) (global.get $B_GAIN_OUT) (global.get $S_GAIN_OUT)
      (global.get $Q_BUF_A) (global.get $ERB_RAW)
      (i32.const 24) (i32.const 64) (f32.const 0.00018))

    (local.set $i (i32.const 0))
    (loop $l_gain
      (local.set $g (call $sigmoid_f32 (f32.load (i32.add (global.get $ERB_RAW) (i32.shl (local.get $i) (i32.const 2))))))
      ;; Modulate with acoustic band SNR + VAD probability
      (local.set $snr (f32.load (i32.add (global.get $FEAT_F32) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $g
        (f32.mul (local.get $g)
          (f32.add (f32.const 0.20) (f32.mul (f32.const 0.80) (call $sigmoid_f32 (f32.add (local.get $snr) (global.get $vad_ema)))))))
      ;; RNNoise perceptual post-filter sharpening: g * sin(pi/2 * g)
      (local.set $g_post (f32.mul (local.get $g) (call $sin_f32 (f32.mul (f32.const 1.5707963) (local.get $g)))))
      ;; Temporal attack/release smoothing against musical noise
      (local.set $gp (f32.load (i32.add (global.get $PREV_GAIN) (i32.shl (local.get $i) (i32.const 2)))))
      (f32.gt (local.get $g_post) (local.get $gp))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $g_post (f32.add (f32.mul (f32.const 0.35) (local.get $gp)) (f32.mul (f32.const 0.65) (local.get $g_post))))
        )
        (else
          (local.set $g_post (f32.add (f32.mul (f32.const 0.72) (local.get $gp)) (f32.mul (f32.const 0.28) (local.get $g_post))))
        )
      )
      (f32.store (i32.add (global.get $GAIN_BAND) (i32.shl (local.get $i) (i32.const 2))) (local.get $g_post))
      (f32.store (i32.add (global.get $PREV_GAIN) (i32.shl (local.get $i) (i32.const 2))) (local.get $g_post))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_gain)
    )

    ;; Vectorized spectral floor enforcement [0.025, 1.0] via relaxed_laneselect
    (local.set $v_floor (f32x4.splat (f32.const 0.025)))
    (local.set $i (i32.const 0))
    (loop $l_floor
      (local.set $v_g (v128.load (i32.add (global.get $GAIN_BAND) (local.get $i))))
      (local.set $v_mask (f32x4.gt (local.get $v_g) (local.get $v_floor)))
      (local.set $v_g (i8x16.relaxed_laneselect (local.get $v_g) (local.get $v_floor) (local.get $v_mask)))
      (v128.store (i32.add (global.get $GAIN_BAND) (local.get $i)) (local.get $v_g))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (i32.lt_u (local.get $i) (i32.const 96))
      (@metadata.code.branch_hint "\01")
      (br_if $l_floor)
    )

    (local.get $vad_prob)
  )

  ;; --------------------------------------------------------------------------
  ;; Interpolate 22 Bark Gains -> 129 FFT Bins, Apply Comb + Spectral Mask
  ;; --------------------------------------------------------------------------
  (func $apply_erb_gains
    (local $b i32)
    (local $bin0 i32)
    (local $bin1 i32)
    (local $span i32)
    (local $j i32)
    (local $idx i32)
    (local $frac f32)
    (local $g0 f32)
    (local $g1 f32)
    (local $g f32)
    (local $pg f32)
    (local $xr f32)
    (local $xi f32)
    (local $pr f32)
    (local $pi f32)
    (local $off i32)
    (local $sym_off i32)

    ;; Linearly interpolate band gains onto FFT bins [0..128]
    (local.set $b (i32.const 0))
    (loop $l_ib
      (local.set $bin0 (i32.load (i32.add (global.get $BAND_BINS) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $bin1 (i32.load (i32.add (global.get $BAND_BINS) (i32.shl (i32.add (local.get $b) (i32.const 1)) (i32.const 2)))))
      (local.set $span (i32.sub (local.get $bin1) (local.get $bin0)))
      (local.set $g0 (f32.load (i32.add (global.get $GAIN_BAND) (i32.shl (local.get $b) (i32.const 2)))))
      (local.set $g1
        (f32.load (i32.add (global.get $GAIN_BAND)
          (i32.shl (select (i32.add (local.get $b) (i32.const 1)) (i32.const 21) (i32.lt_u (local.get $b) (i32.const 21))) (i32.const 2)))))
      (local.set $j (i32.const 0))
      (loop $l_ij
        (local.set $frac (f32.div (f32.convert_i32_u (local.get $j)) (f32.convert_i32_u (local.get $span))))
        (local.set $idx (i32.add (local.get $bin0) (local.get $j)))
        (local.set $g (f32.add (f32.mul (f32.sub (f32.const 1.0) (local.get $frac)) (local.get $g0)) (f32.mul (local.get $frac) (local.get $g1))))
        (f32.store (i32.add (global.get $BIN_GAIN) (i32.shl (local.get $idx) (i32.const 2))) (local.get $g))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (i32.lt_u (local.get $j) (local.get $span))
        (@metadata.code.branch_hint "\01")
        (br_if $l_ij)
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_ib)
    )
    (f32.store (i32.add (global.get $BIN_GAIN) (i32.const 512)) (f32.load (i32.add (global.get $GAIN_BAND) (i32.const 84))))

    ;; Apply gentle pitch comb filter (low frequencies) + ERB spectral gain + Hermitian symmetry
    (local.set $pg (f32.mul (f32.const 0.18) (global.get $vad_ema)))
    (local.set $j (i32.const 0))
    (loop $l_apply
      (local.set $off (i32.shl (local.get $j) (i32.const 2)))
      (local.set $g (f32.load (i32.add (global.get $BIN_GAIN) (local.get $off))))
      (local.set $xr (f32.load (i32.add (global.get $FFT_RE) (local.get $off))))
      (local.set $xi (f32.load (i32.add (global.get $FFT_IM) (local.get $off))))

      ;; Pitch comb blend on lower 48 harmonic bins
      (i32.lt_u (local.get $j) (i32.const 48))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $pr (f32.load (i32.add (global.get $PITCH_RE) (local.get $off))))
          (local.set $pi (f32.load (i32.add (global.get $PITCH_IM) (local.get $off))))
          (local.set $xr (f32.add (f32.mul (f32.sub (f32.const 1.0) (local.get $pg)) (local.get $xr)) (f32.mul (local.get $pg) (local.get $pr))))
          (local.set $xi (f32.add (f32.mul (f32.sub (f32.const 1.0) (local.get $pg)) (local.get $xi)) (f32.mul (local.get $pg) (local.get $pi))))
        )
      )

      (local.set $xr (f32.mul (local.get $xr) (local.get $g)))
      (local.set $xi (f32.mul (local.get $xi) (local.get $g)))
      (f32.store (i32.add (global.get $FFT_RE) (local.get $off)) (local.get $xr))
      (f32.store (i32.add (global.get $FFT_IM) (local.get $off)) (local.get $xi))

      ;; Mirror conjugate for bins 1..127 -> 255..129
      (i32.and (i32.gt_u (local.get $j) (i32.const 0)) (i32.lt_u (local.get $j) (i32.const 128)))
      (@metadata.code.branch_hint "\01")
      (if
        (then
          (local.set $sym_off (i32.shl (i32.sub (i32.const 256) (local.get $j)) (i32.const 2)))
          (f32.store (i32.add (global.get $FFT_RE) (local.get $sym_off)) (local.get $xr))
          (f32.store (i32.add (global.get $FFT_IM) (local.get $sym_off)) (f32.neg (local.get $xi)))
        )
      )

      (local.set $j (i32.add (local.get $j) (i32.const 1)))
      (i32.le_u (local.get $j) (i32.const 128))
      (@metadata.code.branch_hint "\01")
      (br_if $l_apply)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Process One 128-Sample Audio Hop Through Complete RNNoise Pipeline
  ;; --------------------------------------------------------------------------
  (func $process_frame (param $frame_idx i32) (result f32)
    (local $i i32)
    (local $in_base i32)
    (local $out_base i32)
    (local $samp f32)
    (local $lag i32)
    (local $p_idx i32)
    (local $vad_prob f32)

    (local.set $in_base (i32.add (global.get $AUDIO_IN) (i32.shl (i32.mul (local.get $frame_idx) (i32.const 128)) (i32.const 2))))
    (local.set $out_base (i32.add (global.get $AUDIO_OUT) (i32.shl (i32.mul (local.get $frame_idx) (i32.const 128)) (i32.const 2))))

    ;; 1. Build 256-sample windowed analysis frame (prev 128 + curr 128)
    ;;    and push current 128 samples into pitch delay ring buffer
    (local.set $i (i32.const 0))
    (loop $l_an1
      (local.set $samp (f32.load (i32.add (global.get $IN_PREV) (i32.shl (local.get $i) (i32.const 2)))))
      (f32.store (i32.add (global.get $FFT_RE) (i32.shl (local.get $i) (i32.const 2)))
        (f32.mul (local.get $samp) (f32.load (i32.add (global.get $WIN_TBL) (i32.shl (local.get $i) (i32.const 2))))))
      (f32.store (i32.add (global.get $FFT_IM) (i32.shl (local.get $i) (i32.const 2))) (f32.const 0.0))

      (local.set $samp (f32.load (i32.add (local.get $in_base) (i32.shl (local.get $i) (i32.const 2)))))
      (f32.store (i32.add (global.get $IN_PREV) (i32.shl (local.get $i) (i32.const 2))) (local.get $samp))
      (f32.store (i32.add (global.get $FFT_RE) (i32.shl (i32.add (local.get $i) (i32.const 128)) (i32.const 2)))
        (f32.mul (local.get $samp) (f32.load (i32.add (global.get $WIN_TBL) (i32.shl (i32.add (local.get $i) (i32.const 128)) (i32.const 2))))))
      (f32.store (i32.add (global.get $FFT_IM) (i32.shl (i32.add (local.get $i) (i32.const 128)) (i32.const 2))) (f32.const 0.0))

      (local.set $p_idx (i32.and (i32.add (global.get $pitch_pos) (local.get $i)) (i32.const 511)))
      (f32.store (i32.add (global.get $PITCH_RING) (i32.shl (local.get $p_idx) (i32.const 2))) (local.get $samp))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 128))
      (@metadata.code.branch_hint "\01")
      (br_if $l_an1)
    )
    (global.set $pitch_pos (i32.and (i32.add (global.get $pitch_pos) (i32.const 128)) (i32.const 511)))

    ;; 2. Estimate pitch lag & build windowed pitch-delayed frame
    (local.set $lag (call $estimate_pitch_lag))
    (local.set $i (i32.const 0))
    (loop $l_pwin
      (local.set $p_idx
        (i32.and
          (i32.sub (i32.add (global.get $pitch_pos) (local.get $i)) (i32.add (i32.const 256) (local.get $lag)))
          (i32.const 511)))
      (local.set $samp (f32.load (i32.add (global.get $PITCH_RING) (i32.shl (local.get $p_idx) (i32.const 2)))))
      (f32.store (i32.add (global.get $PITCH_RE) (i32.shl (local.get $i) (i32.const 2)))
        (f32.mul (local.get $samp) (f32.load (i32.add (global.get $WIN_TBL) (i32.shl (local.get $i) (i32.const 2))))))
      (f32.store (i32.add (global.get $PITCH_IM) (i32.shl (local.get $i) (i32.const 2))) (f32.const 0.0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $l_pwin)
    )

    ;; 3. Forward 256-pt FFT on both analysis and pitch-delayed frames
    (call $fft256 (global.get $FFT_RE) (global.get $FFT_IM) (i32.const 0))
    (call $fft256 (global.get $PITCH_RE) (global.get $PITCH_IM) (i32.const 0))

    ;; 4. Bark filterbank + 42-element acoustic feature extraction
    (call $compute_bark_bands)
    (call $extract_features (local.get $lag))

    ;; 5. 3-Layer Quantized Recurrent GRU Inference -> ERB gains + VAD
    (local.set $vad_prob (call $run_rnnoise_gru))

    ;; 6. Apply ERB spectral mask & pitch comb filter, then inverse FFT
    (call $apply_erb_gains)
    (call $fft256 (global.get $FFT_RE) (global.get $FFT_IM) (i32.const 1))

    ;; 7. Synthesis sine window + 50% overlap-add output
    (local.set $i (i32.const 0))
    (loop $l_ola
      (local.set $samp
        (f32.add
          (f32.load (i32.add (global.get $OLA_BUF) (i32.shl (local.get $i) (i32.const 2))))
          (f32.mul
            (f32.load (i32.add (global.get $FFT_RE) (i32.shl (local.get $i) (i32.const 2))))
            (f32.load (i32.add (global.get $WIN_TBL) (i32.shl (local.get $i) (i32.const 2)))))))
      (f32.store (i32.add (local.get $out_base) (i32.shl (local.get $i) (i32.const 2))) (local.get $samp))

      (f32.store (i32.add (global.get $OLA_BUF) (i32.shl (local.get $i) (i32.const 2)))
        (f32.mul
          (f32.load (i32.add (global.get $FFT_RE) (i32.shl (i32.add (local.get $i) (i32.const 128)) (i32.const 2))))
          (f32.load (i32.add (global.get $WIN_TBL) (i32.shl (i32.add (local.get $i) (i32.const 128)) (i32.const 2))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 128))
      (@metadata.code.branch_hint "\01")
      (br_if $l_ola)
    )

    (local.get $vad_prob)
  )

  ;; --------------------------------------------------------------------------
  ;; Reset All Mutable Runtime State for Strict Idempotency
  ;; --------------------------------------------------------------------------
  (func $reset_state
    (local $i i32)
    (memory.fill (global.get $IN_PREV) (i32.const 0) (i32.const 512))
    (memory.fill (global.get $OLA_BUF) (i32.const 0) (i32.const 512))
    (memory.fill (global.get $PITCH_RING) (i32.const 0) (i32.const 2048))
    (memory.fill (global.get $CEP_HIST) (i32.const 0) (i32.const 192))
    (memory.fill (global.get $VAD_H) (i32.const 0) (i32.const 128))
    (memory.fill (global.get $NOISE_H) (i32.const 0) (i32.const 192))
    (memory.fill (global.get $DENOISE_H) (i32.const 0) (i32.const 256))
    (memory.fill (global.get $DENSE_IN_OUT) (i32.const 0) (i32.const 128))

    (local.set $i (i32.const 0))
    (loop $l_init_g
      (f32.store (i32.add (global.get $PREV_GAIN) (i32.shl (local.get $i) (i32.const 2))) (f32.const 0.5))
      (f32.store (i32.add (global.get $NOISE_FLOOR) (i32.shl (local.get $i) (i32.const 2))) (f32.const -1.2))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 22))
      (@metadata.code.branch_hint "\01")
      (br_if $l_init_g)
    )

    (global.set $cep_idx (i32.const 0))
    (global.set $pitch_pos (i32.const 0))
    (global.set $vad_ema (f32.const 0.5))
  )

  ;; --------------------------------------------------------------------------
  ;; FNV-1a 64-bit Checksum Helper
  ;; --------------------------------------------------------------------------
  (func $fnv1a_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $f i32)
    (local $i i32)
    (local $vad f32)
    (local $h i64)
    (local $q i32)
    (local $samp f32)

    ;; Full deterministic initialization & state reset
    (call $init_dsp_tables)
    (call $init_network_weights)
    (call $synthesize_noisy_speech)
    (call $reset_state)

    (local.set $h (i64.const 14695981039346656037))

    ;; Process 128 consecutive frames (1.024 seconds of 16 kHz voice stream)
    (local.set $f (i32.const 0))
    (loop $l_frame
      (local.set $vad (call $process_frame (local.get $f)))

      ;; Mix quantized VAD probability and ERB gains into checksum
      (local.set $q (i32.trunc_sat_f32_s (f32.mul (local.get $vad) (f32.const 10000.0))))
      (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $q))))

      (local.set $i (i32.const 0))
      (loop $l_hg
        (local.set $q
          (i32.trunc_sat_f32_s
            (f32.mul
              (f32.load (i32.add (global.get $GAIN_BAND) (i32.shl (local.get $i) (i32.const 2))))
              (f32.const 10000.0))))
        (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (local.get $q))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (i32.const 22))
        (@metadata.code.branch_hint "\01")
        (br_if $l_hg)
      )

      (local.set $f (i32.add (local.get $f) (i32.const 1)))
      (i32.lt_u (local.get $f) (global.get $NUM_FRAMES))
      (@metadata.code.branch_hint "\01")
      (br_if $l_frame)
    )

    ;; Mix all 16384 denoised PCM output samples (quantized to 16-bit PCM)
    (local.set $i (i32.const 0))
    (loop $l_hpcm
      (local.set $samp (f32.load (i32.add (global.get $AUDIO_OUT) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $samp (f32.min (f32.max (local.get $samp) (f32.const -1.0)) (f32.const 1.0)))
      (local.set $q (i32.trunc_sat_f32_s (f32.mul (local.get $samp) (f32.const 32767.0))))
      (local.set $h (call $fnv1a_mix (local.get $h) (i64.extend_i32_u (i32.and (local.get $q) (i32.const 0xFFFF)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 16384))
      (@metadata.code.branch_hint "\01")
      (br_if $l_hpcm)
    )

    (local.get $h)
  )
)

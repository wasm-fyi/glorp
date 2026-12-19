(module
  ;; ===========================================================================
  ;; Parallel 128-Mode Coupled Damped Resonator Bank Synthesizer (Wasm 3.0 WAT)
  ;; Features: multi-memory, exceptions (try_table/tag/throw/throw_ref), relaxed-simd
  ;;
  ;; Synthesizes three physical modal instruments:
  ;;   0. Metallic Church Bell (minor-third carillon + Chladni shell modes)
  ;;   1. Rosewood Marimba (tuned arch-bar bending eigenmodes + cavity modes)
  ;;   2. Bowed Steel Plate (2D Kirchhoff eigenmodes + stick-slip bow + coupling)
  ;; ===========================================================================

  ;; Memory 0 ($bank_mem): Packed 128-mode SoA complex phasor bank (16B aligned)
  ;;   0x0000: re[128]      (512 B) - real phasor displacement x_k[n]
  ;;   0x0200: im[128]      (512 B) - imag phasor velocity y_k[n]
  ;;   0x0400: c_re[128]    (512 B) - damped rotation r_k * cos(w_k)
  ;;   0x0600: c_im[128]    (512 B) - damped rotation r_k * sin(w_k)
  ;;   0x0800: gain[128]    (512 B) - excitation coupling gain g_k
  ;;   0x0A00: couple[128]  (512 B) - nonlinear mode-to-mode coupling kappa_k
  ;;   0x0C00: pan_l[128]   (512 B) - stereo left pan weight
  ;;   0x0E00: pan_r[128]   (512 B) - stereo right pan weight
  (memory $bank_mem 2)

  ;; Memory 1 ($audio_mem): Excitation waveforms, stereo instrument buffers, mix bus
  ;;   0x0000: exc[512]     (2048 B) - mallet / bow excitation force u[n]
  ;;   0x1000: out_l[512]   (2048 B) - current instrument stereo left
  ;;   0x2000: out_r[512]   (2048 B) - current instrument stereo right
  ;;   0x3000: mix_l[512]   (2048 B) - accumulated stereo mix left
  ;;   0x4000: mix_r[512]   (2048 B) - accumulated stereo mix right
  ;;   0x5000: bell_ratios  (12*4 B) - canonical minor-third carillon bell partials
  ;;   0x5100: mar_ratios   (8*4 B)  - arch-bar marimba partials
  (memory $audio_mem 4)

  ;; Canonical carillon church bell partial frequency ratios (12 lower partials)
  (data (memory $audio_mem) (i32.const 0x5000)
    "\00\00\00\3f" ;; 0.5000 Hum
    "\00\00\80\3f" ;; 1.0000 Prime
    "\16\37\98\3f" ;; 1.1892 Tierce (minor 3rd)
    "\32\c8\bf\3f" ;; 1.4983 Quint
    "\00\00\00\40" ;; 2.0000 Nominal
    "\92\44\21\40" ;; 2.5198 Deciem
    "\ab\aa\2a\40" ;; 2.6667 Undeciem
    "\9b\c8\3f\40" ;; 2.9966 Superquint
    "\00\00\80\40" ;; 4.0000 Octave Nominal
    "\33\33\97\40" ;; 4.7250 Upper Tierce
    "\66\66\ac\40" ;; 5.3875 Upper Quint
    "\00\00\c0\40" ;; 6.0000 Twelfth
  )

  ;; Tuned arch-bar rosewood marimba partial ratios
  (data (memory $audio_mem) (i32.const 0x5100)
    "\00\00\80\3f" ;; 1.000 Fundamental
    "\ae\47\7f\40" ;; 3.980 2nd bending mode (tuned to 2 octaves)
    "\33\33\1f\41" ;; 9.950 3rd bending mode
    "\00\00\8c\41" ;; 17.50 4th bending mode
    "\00\00\d0\41" ;; 26.00 5th mode
    "\00\00\0c\42" ;; 35.00 6th mode
    "\00\00\34\42" ;; 45.00 7th mode
    "\00\00\64\42" ;; 57.00 8th mode
  )

  ;; Wasm 3.0 Exception Tags for real-time modal DSP stability & Nyquist guarding
  (tag $exn_nyquist_guard (param i32 f32))  ;; (mode_idx, requested_hz)
  (tag $exn_mode_overload (param i32 f32))  ;; (group_byte_off, peak_energy)

  ;; Constants
  (global $NUM_MODES i32 (i32.const 128))
  (global $BANK_BYTES i32 (i32.const 512))
  (global $NUM_SAMPLES i32 (i32.const 512))
  (global $SAMPLE_RATE f32 (f32.const 48000.0))
  (global $TWO_PI f32 (f32.const 6.283185307179586))
  (global $PI f32 (f32.const 3.141592653589793))
  (global $HALF_PI f32 (f32.const 1.5707963267948966))

  ;; Mutable telemetry counters (reset at start of benchmark for idempotence)
  (global $nyquist_clamps (mut i32) (i32.const 0))
  (global $mild_overloads (mut i32) (i32.const 0))
  (global $hard_overloads (mut i32) (i32.const 0))
  (global $rng_state (mut i64) (i64.const 0))

  ;; ---------------------------------------------------------------------------
  ;; Pure deterministic math helpers: sin, cos, exp(-x), splitmix64
  ;; ---------------------------------------------------------------------------

  ;; Fast minimax sin(x) for arbitrary finite x via range reduction to [-pi/2, pi/2]
  (func $sin_f32 (param $x f32) (result f32)
    (local $k f32)
    (local $y f32)
    (local $y2 f32)
    ;; Reduce x into [-pi, pi]
    (local.set $k (f32.nearest (f32.div (local.get $x) (global.get $TWO_PI))))
    (local.set $y (f32.sub (local.get $x) (f32.mul (local.get $k) (global.get $TWO_PI))))
    ;; Fold into [-pi/2, pi/2]
    (if (f32.gt (local.get $y) (global.get $HALF_PI))
      (then (local.set $y (f32.sub (global.get $PI) (local.get $y))))
      (else
        (if (f32.lt (local.get $y) (f32.neg (global.get $HALF_PI)))
          (then (local.set $y (f32.sub (f32.neg (global.get $PI)) (local.get $y))))
        )
      )
    )
    ;; Degree-7 Taylor/minimax polynomial: y * (1 - y^2/6 + y^4/120 - y^6/5040)
    (local.set $y2 (f32.mul (local.get $y) (local.get $y)))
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
    (call $sin_f32 (f32.add (local.get $x) (global.get $HALF_PI)))
  )

  ;; Fast accurate exp(-x) for x >= 0 via halving + rational Padé (4,4)
  (func $exp_neg_f32 (param $x f32) (result f32)
    (local $z f32)
    (local $p f32)
    (if (f32.le (local.get $x) (f32.const 0.0))
      (then (return (f32.const 1.0)))
    )
    (if (f32.ge (local.get $x) (f32.const 20.0))
      (then (return (f32.const 0.0)))
    )
    ;; Scale z = x / 16 so z in [0, 1.25], compute exp(-z), square 4 times
    (local.set $z (f32.mul (local.get $x) (f32.const 0.0625)))
    ;; 1 - z + z^2/2 - z^3/6 + z^4/24 - z^5/120
    (local.set $p
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (f32.neg (local.get $z))
          (f32.add
            (f32.const 1.0)
            (f32.mul
              (local.get $z)
              (f32.add
                (f32.const -0.5)
                (f32.mul
                  (local.get $z)
                  (f32.add
                    (f32.const 0.16666667)
                    (f32.mul
                      (local.get $z)
                      (f32.add
                        (f32.const -0.041666668)
                        (f32.mul (local.get $z) (f32.const 0.008333334))))))))))))
    ;; Square 4 times: p^16
    (local.set $p (f32.mul (local.get $p) (local.get $p)))
    (local.set $p (f32.mul (local.get $p) (local.get $p)))
    (local.set $p (f32.mul (local.get $p) (local.get $p)))
    (f32.mul (local.get $p) (local.get $p))
  )

  ;; Deterministic PRNG returning float in [-1.0, 1.0]
  (func $rand_signed (result f32)
    (local $z i64)
    (global.set $rng_state (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (global.get $rng_state))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (local.set $z (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31))))
    (f32.sub
      (f32.mul
        (f32.convert_i32_u (i32.wrap_i64 (i64.shr_u (local.get $z) (i64.const 40))))
        (f32.const 0.00000011920929)) ;; 1 / 2^23
      (f32.const 1.0))
  )

  ;; ---------------------------------------------------------------------------
  ;; Nyquist Guard & Mode Parameter Writer (uses Wasm 3.0 throw / try_table)
  ;; ---------------------------------------------------------------------------

  (func $validate_mode_freq (param $k i32) (param $hz f32) (result f32)
    (if (f32.gt (local.get $hz) (f32.const 21500.0))
      (then
        (throw $exn_nyquist_guard (local.get $k) (local.get $hz))
      )
    )
    (local.get $hz)
  )

  (func $set_mode_params
    (param $k i32)
    (param $raw_hz f32)
    (param $decay_rate f32)
    (param $gain f32)
    (param $couple f32)
    (param $pan f32) ;; in [0.0, 1.0]
    (local $hz f32)
    (local $ex_k i32)
    (local $ex_hz f32)
    (local $w f32)
    (local $r f32)
    (local $off i32)
    (local $g f32)

    (local.set $g (local.get $gain))

    ;; Catch Nyquist violation via Wasm 3.0 try_table and fold frequency safely
    (block $after_guard
      (block $on_nyquist (result i32 f32)
        (try_table (catch $exn_nyquist_guard $on_nyquist)
          (local.set $hz (call $validate_mode_freq (local.get $k) (local.get $raw_hz)))
          (br $after_guard)
        )
        (br $after_guard)
      )
      (local.set $ex_hz)
      (local.set $ex_k)
      (global.set $nyquist_clamps (i32.add (global.get $nyquist_clamps) (i32.const 1)))
      ;; Fold high-order harmonic gently into [15500, 20500] Hz with reduced amplitude
      (local.set $hz
        (f32.add
          (f32.const 15500.0)
          (f32.mul
            (f32.convert_i32_u (i32.rem_u (i32.mul (local.get $ex_k) (i32.const 37)) (i32.const 100)))
            (f32.const 48.0))))
      (local.set $g (f32.mul (local.get $g) (f32.const 0.28)))
    )

    (local.set $off (i32.shl (local.get $k) (i32.const 2)))
    (local.set $w (f32.div (f32.mul (global.get $TWO_PI) (local.get $hz)) (global.get $SAMPLE_RATE)))
    (local.set $r (call $exp_neg_f32 (f32.div (local.get $decay_rate) (global.get $SAMPLE_RATE))))

    (f32.store $bank_mem (i32.add (i32.const 0x0400) (local.get $off)) (f32.mul (local.get $r) (call $cos_f32 (local.get $w))))
    (f32.store $bank_mem (i32.add (i32.const 0x0600) (local.get $off)) (f32.mul (local.get $r) (call $sin_f32 (local.get $w))))
    (f32.store $bank_mem (i32.add (i32.const 0x0800) (local.get $off)) (local.get $g))
    (f32.store $bank_mem (i32.add (i32.const 0x0A00) (local.get $off)) (local.get $couple))
    (f32.store $bank_mem (i32.add (i32.const 0x0C00) (local.get $off)) (call $cos_f32 (f32.mul (local.get $pan) (global.get $HALF_PI))))
    (f32.store $bank_mem (i32.add (i32.const 0x0E00) (local.get $off)) (call $sin_f32 (f32.mul (local.get $pan) (global.get $HALF_PI))))
  )

  ;; ---------------------------------------------------------------------------
  ;; Preset Generators (Church Bell, Rosewood Marimba, Bowed Steel Plate)
  ;; ---------------------------------------------------------------------------

  (func $configure_preset (param $preset i32)
    (local $k i32)
    (local $kf f32)
    (local $ratio f32)
    (local $hz f32)
    (local $decay f32)
    (local $gain f32)
    (local $couple f32)
    (local $pan f32)
    (local $m i32)
    (local $n i32)

    ;; Zero resonator phasor state (re[128], im[128])
    (memory.fill $bank_mem (i32.const 0) (i32.const 0) (i32.const 1024))

    (local.set $k (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $k) (global.get $NUM_MODES)))
        (local.set $kf (f32.convert_i32_u (local.get $k)))
        (local.set $pan (f32.add (f32.const 0.15) (f32.mul (f32.const 0.70) (f32.div (local.get $kf) (f32.const 127.0)))))

        (if (i32.eq (local.get $preset) (i32.const 0))
          (then
            ;; Preset 0: Metallic Church Bell (f0 = 330 Hz)
            (if (i32.lt_u (local.get $k) (i32.const 12))
              (then
                (local.set $ratio (f32.load $audio_mem (i32.add (i32.const 0x5000) (i32.shl (local.get $k) (i32.const 2)))))
              )
              (else
                ;; Upper Chladni bronze shell modes: r ~ 1.45 * (k - 5)^1.32 + subtle beating pairs
                (local.set $ratio
                  (f32.add
                    (f32.mul (f32.sub (local.get $kf) (f32.const 5.0)) (f32.const 0.72))
                    (f32.mul (f32.const 0.008) (f32.mul (local.get $kf) (local.get $kf)))))
              )
            )
            (local.set $hz (f32.mul (f32.const 330.0) (local.get $ratio)))
            (local.set $decay (f32.add (f32.const 0.65) (f32.mul (local.get $kf) (f32.const 0.14))))
            (local.set $gain (f32.div (f32.const 0.36) (f32.add (f32.const 1.0) (f32.mul (local.get $kf) (f32.const 0.11)))))
            (local.set $couple (f32.const 0.0028))
          )
          (else
            (if (i32.eq (local.get $preset) (i32.const 1))
              (then
                ;; Preset 1: Rosewood Marimba (f0 = 261.63 Hz)
                (if (i32.lt_u (local.get $k) (i32.const 8))
                  (then
                    (local.set $ratio (f32.load $audio_mem (i32.add (i32.const 0x5100) (i32.shl (local.get $k) (i32.const 2)))))
                    (local.set $gain (f32.div (f32.const 0.52) (f32.add (f32.const 1.0) (f32.mul (local.get $kf) (f32.const 0.45)))))
                  )
                  (else
                    ;; Sympathetic resonator tube & rosewood body modes
                    (local.set $ratio (f32.add (f32.const 2.0) (f32.mul (local.get $kf) (f32.const 0.68))))
                    (local.set $gain (f32.div (f32.const 0.14) (f32.add (f32.const 1.0) (f32.mul (local.get $kf) (f32.const 0.16)))))
                  )
                )
                (local.set $hz (f32.mul (f32.const 261.63) (local.get $ratio)))
                ;; Wood damps upper partials rapidly
                (local.set $decay (f32.add (f32.const 2.4) (f32.mul (local.get $kf) (f32.const 0.42))))
                (local.set $couple (f32.const 0.0006))
              )
              (else
                ;; Preset 2: Bowed Steel Plate (2D Kirchhoff eigenmodes f_{m,n} = f0 * (m^2 + 1.37 n^2))
                (local.set $m (i32.add (i32.rem_u (local.get $k) (i32.const 12)) (i32.const 1)))
                (local.set $n (i32.add (i32.div_u (local.get $k) (i32.const 12)) (i32.const 1)))
                (local.set $ratio
                  (f32.add
                    (f32.convert_i32_u (i32.mul (local.get $m) (local.get $m)))
                    (f32.mul (f32.const 1.37) (f32.convert_i32_u (i32.mul (local.get $n) (local.get $n))))))
                (local.set $hz (f32.mul (f32.const 98.0) (local.get $ratio)))
                (local.set $decay (f32.add (f32.const 0.45) (f32.mul (local.get $kf) (f32.const 0.08))))
                (local.set $gain (f32.div (f32.const 0.34) (f32.add (f32.const 1.0) (f32.mul (local.get $kf) (f32.const 0.06)))))
                ;; Strong plate geometric nonlinearity -> triggers coupled mode shimmer & overload guard
                (local.set $couple (f32.const 0.0085))
              )
            )
          )
        )

        (call $set_mode_params
          (local.get $k)
          (local.get $hz)
          (local.get $decay)
          (local.get $gain)
          (local.get $couple)
          (local.get $pan))

        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Generate excitation force waveform u[0..511] in $audio_mem[0x0000..]
  (func $build_excitation (param $preset i32)
    (local $n i32)
    (local $nf f32)
    (local $u f32)
    (local $env f32)

    (local.set $n (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $n) (global.get $NUM_SAMPLES)))
        (local.set $nf (f32.convert_i32_u (local.get $n)))

        (if (i32.eq (local.get $preset) (i32.const 0))
          (then
            ;; Hard bronze clapper strike: sharp raised-cosine impulse (24 samples) + micro-rebound
            (if (i32.lt_u (local.get $n) (i32.const 24))
              (then
                (local.set $u
                  (f32.mul
                    (f32.const 1.85)
                    (call $sin_f32 (f32.mul (global.get $PI) (f32.div (local.get $nf) (f32.const 24.0))))))
              )
              (else
                (if (i32.and (i32.ge_u (local.get $n) (i32.const 210)) (i32.lt_u (local.get $n) (i32.const 232)))
                  (then
                    (local.set $u
                      (f32.mul
                        (f32.const 0.95)
                        (call $sin_f32 (f32.mul (global.get $PI) (f32.div (f32.sub (local.get $nf) (f32.const 210.0)) (f32.const 22.0))))))
                  )
                  (else (local.set $u (f32.const 0.0)))
                )
              )
            )
          )
          (else
            (if (i32.eq (local.get $preset) (i32.const 1))
              (then
                ;; Soft yarn mallet strike: smooth 48-sample Hann pulse + gentle wood click noise
                (if (i32.lt_u (local.get $n) (i32.const 48))
                  (then
                    (local.set $env
                      (f32.mul
                        (f32.const 0.5)
                        (f32.sub (f32.const 1.0) (call $cos_f32 (f32.mul (global.get $TWO_PI) (f32.div (local.get $nf) (f32.const 48.0)))))))
                    (local.set $u
                      (f32.mul
                        (local.get $env)
                        (f32.add (f32.const 1.35) (f32.mul (f32.const 0.18) (call $rand_signed)))))
                  )
                  (else (local.set $u (f32.const 0.0)))
                )
              )
              (else
                ;; Continuous stick-slip bow friction on steel plate (nonlinear Helmholtz saw + rosin noise)
                (local.set $env
                  (f32.sub
                    (f32.const 1.0)
                    (call $exp_neg_f32 (f32.mul (local.get $nf) (f32.const 0.015)))))
                (local.set $u
                  (f32.mul
                    (local.get $env)
                    (f32.add
                      (f32.mul
                        (f32.const 1.45)
                        (call $sin_f32 (f32.mul (local.get $nf) (f32.const 0.085))))
                      (f32.add
                        (f32.mul (f32.const 0.65) (call $sin_f32 (f32.mul (local.get $nf) (f32.const 0.255))))
                        (f32.mul (f32.const 0.32) (call $rand_signed))))))
              )
            )
          )
        )

        (f32.store $audio_mem (i32.shl (local.get $n) (i32.const 2)) (local.get $u))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Vectorized Relaxed-SIMD 128-Mode Resonator Step with Overload Guard
  ;; ---------------------------------------------------------------------------

  ;; Check SIMD group peak energy; throw $exn_mode_overload if above physical displacement threshold
  (func $check_group_stability (param $off i32) (param $x v128) (param $y v128)
    (local $e2 v128)
    (local $sum f32)
    (local.set $e2 (f32x4.relaxed_madd (local.get $y) (local.get $y) (f32x4.mul (local.get $x) (local.get $x))))
    (local.set $sum
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $e2)) (f32x4.extract_lane 1 (local.get $e2)))
        (f32.add (f32x4.extract_lane 2 (local.get $e2)) (f32x4.extract_lane 3 (local.get $e2)))))
    (if (f32.gt (local.get $sum) (f32.const 28.0))
      (then
        (throw $exn_mode_overload (local.get $off) (local.get $sum))
      )
    )
  )

  ;; Step all 128 coupled modes by 1 sample using Relaxed-SIMD + nested try_table / catch_ref / throw_ref
  (func $step_modal_bank (param $sample_idx i32) (param $u f32)
    (local $off i32)
    (local $v_u v128)
    (local $v_prev v128)
    (local $x v128)
    (local $y v128)
    (local $cr v128)
    (local $ci v128)
    (local $gn v128)
    (local $cp v128)
    (local $pl v128)
    (local $pr v128)
    (local $nx v128)
    (local $ny v128)
    (local $acc_l v128)
    (local $acc_r v128)
    (local $v_lo v128)
    (local $v_hi v128)
    (local $out_l f32)
    (local $out_r f32)
    (local $ex_off i32)
    (local $ex_e f32)
    (local $ex exnref)
    (local $damp v128)

    (local.set $v_u (f32x4.splat (local.get $u)))
    (local.set $v_prev (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $acc_l (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $acc_r (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $v_lo (v128.const f32x4 -6.0 -6.0 -6.0 -6.0))
    (local.set $v_hi (v128.const f32x4 6.0 6.0 6.0 6.0))

    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (global.get $BANK_BYTES)))

        (local.set $x (v128.load $bank_mem (local.get $off)))
        (local.set $y (v128.load $bank_mem (i32.add (i32.const 0x0200) (local.get $off))))
        (local.set $cr (v128.load $bank_mem (i32.add (i32.const 0x0400) (local.get $off))))
        (local.set $ci (v128.load $bank_mem (i32.add (i32.const 0x0600) (local.get $off))))
        (local.set $gn (v128.load $bank_mem (i32.add (i32.const 0x0800) (local.get $off))))
        (local.set $cp (v128.load $bank_mem (i32.add (i32.const 0x0A00) (local.get $off))))
        (local.set $pl (v128.load $bank_mem (i32.add (i32.const 0x0C00) (local.get $off))))
        (local.set $pr (v128.load $bank_mem (i32.add (i32.const 0x0E00) (local.get $off))))

        ;; Complex damped rotation with Relaxed-SIMD FMA + nonlinear coupling from adjacent mode group
        ;; nx = (x * cr - y * ci) + gain * u + couple * prev_group_x
        (local.set $nx
          (f32x4.relaxed_madd
            (local.get $cp)
            (local.get $v_prev)
            (f32x4.relaxed_madd
              (local.get $gn)
              (local.get $v_u)
              (f32x4.relaxed_nmadd
                (local.get $y)
                (local.get $ci)
                (f32x4.mul (local.get $x) (local.get $cr))))))

        ;; ny = x * ci + y * cr
        (local.set $ny
          (f32x4.relaxed_madd
            (local.get $y)
            (local.get $cr)
            (f32x4.mul (local.get $x) (local.get $ci))))

        ;; Stability & physical displacement overload monitor via nested try_table + catch_ref + throw_ref
        (block $after_check
          (block $outer_overload (result i32 f32)
            (try_table (catch $exn_mode_overload $outer_overload)
              (block $inner_overload (result i32 f32 exnref)
                (try_table (catch_ref $exn_mode_overload $inner_overload)
                  (call $check_group_stability (local.get $off) (local.get $nx) (local.get $ny))
                  (br $after_check)
                )
                (br $after_check)
              )
              ;; Inner handler: mild overload -> smooth physical air-damping; severe -> rethrow via throw_ref
              (local.set $ex)
              (local.set $ex_e)
              (local.set $ex_off)
              (if (f32.gt (local.get $ex_e) (f32.const 55.0))
                (then
                  (throw_ref (local.get $ex))
                )
              )
              (global.set $mild_overloads (i32.add (global.get $mild_overloads) (i32.const 1)))
              (local.set $damp (v128.const f32x4 0.82 0.82 0.82 0.82))
              (local.set $nx (f32x4.mul (local.get $nx) (local.get $damp)))
              (local.set $ny (f32x4.mul (local.get $ny) (local.get $damp)))
              (br $after_check)
            )
            (br $after_check)
          )
          ;; Outer handler: severe overload -> strong physical dissipation clamp
          (local.set $ex_e)
          (local.set $ex_off)
          (global.set $hard_overloads (i32.add (global.get $hard_overloads) (i32.const 1)))
          (local.set $nx (f32x4.relaxed_min (local.get $v_hi) (f32x4.relaxed_max (local.get $v_lo) (f32x4.mul (local.get $nx) (v128.const f32x4 0.58 0.58 0.58 0.58)))))
          (local.set $ny (f32x4.relaxed_min (local.get $v_hi) (f32x4.relaxed_max (local.get $v_lo) (f32x4.mul (local.get $ny) (v128.const f32x4 0.58 0.58 0.58 0.58)))))
        )

        (v128.store $bank_mem (local.get $off) (local.get $nx))
        (v128.store $bank_mem (i32.add (i32.const 0x0200) (local.get $off)) (local.get $ny))

        ;; Accumulate stereo L/R output across all 128 modes via Relaxed-SIMD FMA
        (local.set $acc_l (f32x4.relaxed_madd (local.get $nx) (local.get $pl) (local.get $acc_l)))
        (local.set $acc_r (f32x4.relaxed_madd (local.get $nx) (local.get $pr) (local.get $acc_r)))

        ;; Pass nonlinear energy proxy to next adjacent 4-mode cluster
        (local.set $v_prev (f32x4.mul (local.get $nx) (f32x4.abs (local.get $nx))))

        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $lp)
      )
    )

    ;; Horizontal sum of 4 SIMD lanes -> scalar stereo sample into $audio_mem
    (local.set $out_l
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $acc_l)) (f32x4.extract_lane 1 (local.get $acc_l)))
        (f32.add (f32x4.extract_lane 2 (local.get $acc_l)) (f32x4.extract_lane 3 (local.get $acc_l)))))
    (local.set $out_r
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $acc_r)) (f32x4.extract_lane 1 (local.get $acc_r)))
        (f32.add (f32x4.extract_lane 2 (local.get $acc_r)) (f32x4.extract_lane 3 (local.get $acc_r)))))

    (local.set $off (i32.shl (local.get $sample_idx) (i32.const 2)))
    (f32.store $audio_mem (i32.add (i32.const 0x1000) (local.get $off)) (local.get $out_l))
    (f32.store $audio_mem (i32.add (i32.const 0x2000) (local.get $off)) (local.get $out_r))
  )

  ;; Render one full 512-sample stereo instrument and mix into $audio_mem[0x3000/0x4000]
  (func $render_instrument (param $preset i32) (param $mix_gain f32)
    (local $n i32)
    (local $off i32)
    (local $vg v128)
    (local $ml v128)
    (local $mr v128)
    (local $ol v128)
    (local $or v128)

    (call $configure_preset (local.get $preset))
    (call $build_excitation (local.get $preset))

    (local.set $n (i32.const 0))
    (block $done_sim
      (loop $lp_sim
        (br_if $done_sim (i32.ge_u (local.get $n) (global.get $NUM_SAMPLES)))
        (call $step_modal_bank
          (local.get $n)
          (f32.load $audio_mem (i32.shl (local.get $n) (i32.const 2))))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp_sim)
      )
    )

    ;; Vectorized Relaxed-SIMD mix accumulation into master stereo bus in $audio_mem
    (local.set $vg (f32x4.splat (local.get $mix_gain)))
    (local.set $off (i32.const 0))
    (block $done_mix
      (loop $lp_mix
        (br_if $done_mix (i32.ge_u (local.get $off) (i32.const 2048)))
        (local.set $ml (v128.load $audio_mem (i32.add (i32.const 0x3000) (local.get $off))))
        (local.set $mr (v128.load $audio_mem (i32.add (i32.const 0x4000) (local.get $off))))
        (local.set $ol (v128.load $audio_mem (i32.add (i32.const 0x1000) (local.get $off))))
        (local.set $or (v128.load $audio_mem (i32.add (i32.const 0x2000) (local.get $off))))
        (v128.store $audio_mem (i32.add (i32.const 0x3000) (local.get $off))
          (f32x4.relaxed_madd (local.get $ol) (local.get $vg) (local.get $ml)))
        (v128.store $audio_mem (i32.add (i32.const 0x4000) (local.get $off))
          (f32x4.relaxed_madd (local.get $or) (local.get $vg) (local.get $mr)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $lp_mix)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $n i32)
    (local $off i32)
    (local $sl f32)
    (local $sr f32)
    (local $ql i32)
    (local $qr i32)
    (local $hash i64)

    ;; Full deterministic reset for strict double-invocation idempotence
    (memory.fill $bank_mem (i32.const 0) (i32.const 0) (i32.const 4096))
    (memory.fill $audio_mem (i32.const 0) (i32.const 0) (i32.const 0x5000))
    (global.set $nyquist_clamps (i32.const 0))
    (global.set $mild_overloads (i32.const 0))
    (global.set $hard_overloads (i32.const 0))
    (global.set $rng_state (i64.const 0x243f6a8885a308d3))

    ;; Synthesize all three 128-mode physical instruments into stereo mix bus
    (call $render_instrument (i32.const 0) (f32.const 0.42)) ;; Metallic Church Bell
    (call $render_instrument (i32.const 1) (f32.const 0.36)) ;; Rosewood Marimba
    (call $render_instrument (i32.const 2) (f32.const 0.34)) ;; Bowed Steel Plate

    ;; Quantize stereo master mix to 16-bit PCM and compute FNV-1a 64-bit checksum
    (local.set $hash (i64.const 0xcbf29ce484222325))
    (local.set $n (i32.const 0))
    (block $done_hash
      (loop $lp_hash
        (br_if $done_hash (i32.ge_u (local.get $n) (global.get $NUM_SAMPLES)))
        (local.set $off (i32.shl (local.get $n) (i32.const 2)))
        (local.set $sl (f32.load $audio_mem (i32.add (i32.const 0x3000) (local.get $off))))
        (local.set $sr (f32.load $audio_mem (i32.add (i32.const 0x4000) (local.get $off))))

        ;; Soft-clip and quantize to signed 16-bit PCM
        (local.set $ql
          (i32.trunc_sat_f32_s
            (f32.nearest
              (f32.min (f32.const 32767.0)
                (f32.max (f32.const -32767.0) (f32.mul (local.get $sl) (f32.const 2048.0)))))))
        (local.set $qr
          (i32.trunc_sat_f32_s
            (f32.nearest
              (f32.min (f32.const 32767.0)
                (f32.max (f32.const -32767.0) (f32.mul (local.get $sr) (f32.const 2048.0)))))))

        (local.set $hash
          (i64.mul
            (i64.xor
              (local.get $hash)
              (i64.or
                (i64.and (i64.extend_i32_u (local.get $ql)) (i64.const 0xFFFF))
                (i64.shl (i64.and (i64.extend_i32_u (local.get $qr)) (i64.const 0xFFFF)) (i64.const 16))))
            (i64.const 0x100000001b3)))

        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp_hash)
      )
    )

    ;; Mix caught Wasm 3.0 exception telemetry into final checksum
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash) (i64.extend_i32_u (global.get $nyquist_clamps)))
        (i64.const 0x100000001b3)))
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash) (i64.shl (i64.extend_i32_u (global.get $mild_overloads)) (i64.const 16)))
        (i64.const 0x100000001b3)))
    (local.set $hash
      (i64.mul
        (i64.xor (local.get $hash) (i64.shl (i64.extend_i32_u (global.get $hard_overloads)) (i64.const 32)))
        (i64.const 0x100000001b3)))

    (local.get $hash)
  )
)

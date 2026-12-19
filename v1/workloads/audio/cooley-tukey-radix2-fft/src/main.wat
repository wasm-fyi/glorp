(module
  ;; ==========================================================================
  ;; In-place Bit-Reversed Cooley-Tukey Radix-2 FFT (Wasm 1.0 MVP)
  ;;
  ;; Linear memory layout (8 pages = 512 KiB, zero dynamic allocations):
  ;;   0x00000 .. 0x07FFF : Signal Buffer A (complex f32 interleaved, max N=4096)
  ;;   0x08000 .. 0x0FFFF : Backup / Reference Buffer B (complex f32, max N=4096)
  ;;   0x10000 .. 0x17FFF : Filter Kernel Spectrum C (complex f32, max N=4096)
  ;;   0x18000 .. 0x1BFFF : Twiddle LUT W_N^k = (cos, -sin) f32 pairs (max N/2=2048)
  ;;   0x1C000 .. 0x1FFFF : Hann Window LUT (f32, max N=4096)
  ;;   0x20000 .. 0x23FFF : Bit-Reversal Permutation LUT (i32, max N=4096)
  ;;   0x24000 .. 0x27FFF : Power Spectrum Scratch Buffer (f32, max N=4096)
  ;; ==========================================================================
  (memory (export "memory") 8)

  ;; Memory base offsets (immutable globals, MVP compliant)
  (global $BUF_A i32 (i32.const 0x00000))
  (global $BUF_B i32 (i32.const 0x08000))
  (global $BUF_C i32 (i32.const 0x10000))
  (global $TWIDDLE_LUT i32 (i32.const 0x18000))
  (global $WINDOW_LUT i32 (i32.const 0x1C000))
  (global $BITREV_LUT i32 (i32.const 0x20000))
  (global $POWER_BUF i32 (i32.const 0x24000))

  ;; Mathematical constants
  (global $PI f64 (f64.const 3.14159265358979323846))
  (global $TWO_PI f64 (f64.const 6.28318530717958647692))
  (global $HALF_PI f64 (f64.const 1.57079632679489661923))
  (global $QUARTER_PI f64 (f64.const 0.78539816339744830962))
  (global $INV_TWO_PI f64 (f64.const 0.15915494309189533577))

  ;; --------------------------------------------------------------------------
  ;; Accurate IEEE-754 f64 polynomial sin/cos on [0, pi/4]
  ;; --------------------------------------------------------------------------
  (func $poly_sin (param $t f64) (result f64)
    (local $t2 f64)
    (local $acc f64)
    (local.set $t2 (f64.mul (local.get $t) (local.get $t)))
    ;; Horner: 1 - t^2/6 + t^4/120 - t^6/5040 + t^8/362880 - t^10/39916800 + t^12/6227020800
    (local.set $acc (f64.const 1.6059043836821614599e-10))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -2.5052108385441718775e-8)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 2.7557319223985890653e-6)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -1.9841269841269841270e-4)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 8.3333333333333333333e-3)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -1.6666666666666666667e-1)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 1.0)))
    (f64.mul (local.get $t) (local.get $acc))
  )

  (func $poly_cos (param $t f64) (result f64)
    (local $t2 f64)
    (local $acc f64)
    (local.set $t2 (f64.mul (local.get $t) (local.get $t)))
    ;; Horner: 1 - t^2/2 + t^4/24 - t^6/720 + t^8/40320 - t^10/3628800 + t^12/479001600
    (local.set $acc (f64.const 2.0876756987868098979e-9))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -2.7557319223985890653e-7)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 2.4801587301587301587e-5)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -1.3888888888888888889e-3)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 4.1666666666666666667e-2)))
    (local.set $acc (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const -0.5)))
    (f64.add (f64.mul (local.get $acc) (local.get $t2)) (f64.const 1.0))
  )

  (func $sin_f64 (param $x f64) (result f64)
    (local $k f64)
    (local $r f64)
    (local $sign f64)
    (local.set $k (f64.floor (f64.mul (local.get $x) (global.get $INV_TWO_PI))))
    (local.set $r (f64.sub (local.get $x) (f64.mul (local.get $k) (global.get $TWO_PI))))
    (local.set $sign (f64.const 1.0))
    (if (f64.ge (local.get $r) (global.get $PI))
      (then
        (local.set $r (f64.sub (local.get $r) (global.get $PI)))
        (local.set $sign (f64.const -1.0))
      )
    )
    (if (f64.gt (local.get $r) (global.get $HALF_PI))
      (then
        (local.set $r (f64.sub (global.get $PI) (local.get $r)))
      )
    )
    (if (f64.gt (local.get $r) (global.get $QUARTER_PI))
      (then
        (return (f64.mul (local.get $sign) (call $poly_cos (f64.sub (global.get $HALF_PI) (local.get $r)))))
      )
    )
    (f64.mul (local.get $sign) (call $poly_sin (local.get $r)))
  )

  (func $cos_f64 (param $x f64) (result f64)
    (local $k f64)
    (local $r f64)
    (local $sign f64)
    (local.set $k (f64.floor (f64.mul (local.get $x) (global.get $INV_TWO_PI))))
    (local.set $r (f64.sub (local.get $x) (f64.mul (local.get $k) (global.get $TWO_PI))))
    (local.set $sign (f64.const 1.0))
    (if (f64.ge (local.get $r) (global.get $PI))
      (then
        (local.set $r (f64.sub (local.get $r) (global.get $PI)))
        (local.set $sign (f64.const -1.0))
      )
    )
    (if (f64.gt (local.get $r) (global.get $HALF_PI))
      (then
        (local.set $r (f64.sub (global.get $PI) (local.get $r)))
        (local.set $sign (f64.neg (local.get $sign)))
      )
    )
    (if (f64.gt (local.get $r) (global.get $QUARTER_PI))
      (then
        (return (f64.mul (local.get $sign) (call $poly_sin (f64.sub (global.get $HALF_PI) (local.get $r)))))
      )
    )
    (f64.mul (local.get $sign) (call $poly_cos (local.get $r)))
  )

  ;; --------------------------------------------------------------------------
  ;; Mix64 hash helper (SplitMix64-inspired finalizer step)
  ;; --------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (i64.add (local.get $v) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; --------------------------------------------------------------------------
  ;; Build half-circle twiddle factor LUT: W_N^k = (cos(2*pi*k/N), -sin(2*pi*k/N))
  ;; Stored as interleaved f32 pairs at $TWIDDLE_LUT for k = 0 .. N/2 - 1
  ;; --------------------------------------------------------------------------
  (func $build_twiddle_lut (param $n i32)
    (local $half i32)
    (local $k i32)
    (local $angle f64)
    (local $step f64)
    (local $addr i32)
    (local.set $half (i32.shr_u (local.get $n) (i32.const 1)))
    (local.set $step (f64.div (global.get $TWO_PI) (f64.convert_i32_u (local.get $n))))
    (local.set $k (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $k) (local.get $half)))
        (local.set $angle (f64.mul (f64.convert_i32_u (local.get $k)) (local.get $step)))
        (local.set $addr (i32.add (global.get $TWIDDLE_LUT) (i32.shl (local.get $k) (i32.const 3))))
        (f32.store (local.get $addr) (f32.demote_f64 (call $cos_f64 (local.get $angle))))
        (f32.store offset=4 (local.get $addr) (f32.demote_f64 (f64.neg (call $sin_f64 (local.get $angle)))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Build bit-reversal permutation LUT at $BITREV_LUT for size N
  ;; Uses incremental bit-reversed counter propagation in O(N)
  ;; --------------------------------------------------------------------------
  (func $build_bitrev_lut (param $n i32)
    (local $i i32)
    (local $j i32)
    (local $bit i32)
    (local $half i32)
    (local.set $half (i32.shr_u (local.get $n) (i32.const 1)))
    (local.set $i (i32.const 0))
    (local.set $j (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (i32.store
          (i32.add (global.get $BITREV_LUT) (i32.shl (local.get $i) (i32.const 2)))
          (local.get $j)
        )
        ;; Advance bit-reversed counter j
        (local.set $bit (local.get $half))
        (block $carry_done
          (loop $carry
            (br_if $carry_done (i32.eqz (i32.and (local.get $j) (local.get $bit))))
            (local.set $j (i32.xor (local.get $j) (local.get $bit)))
            (local.set $bit (i32.shr_u (local.get $bit) (i32.const 1)))
            (br_if $carry (i32.gt_u (local.get $bit) (i32.const 0)))
          )
        )
        (local.set $j (i32.xor (local.get $j) (local.get $bit)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Build Hann window LUT at $WINDOW_LUT: w[i] = 0.5 * (1 - cos(2*pi*i / (N-1)))
  ;; --------------------------------------------------------------------------
  (func $build_hann_window (param $n i32)
    (local $i i32)
    (local $inv_nm1 f64)
    (local $w f64)
    (local.set $inv_nm1 (f64.div (global.get $TWO_PI) (f64.convert_i32_u (i32.sub (local.get $n) (i32.const 1)))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $w
          (f64.mul
            (f64.const 0.5)
            (f64.sub
              (f64.const 1.0)
              (call $cos_f64 (f64.mul (f64.convert_i32_u (local.get $i)) (local.get $inv_nm1)))
            )
          )
        )
        (f32.store
          (i32.add (global.get $WINDOW_LUT) (i32.shl (local.get $i) (i32.const 2)))
          (f32.demote_f64 (local.get $w))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place bit-reversal permutation on interleaved complex f32 buffer
  ;; --------------------------------------------------------------------------
  (func $bit_reverse_permute (param $buf i32) (param $n i32)
    (local $i i32)
    (local $j i32)
    (local $pi i32)
    (local $pj i32)
    (local $re_i f32)
    (local $im_i f32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $j (i32.load (i32.add (global.get $BITREV_LUT) (i32.shl (local.get $i) (i32.const 2)))))
        (if (i32.lt_u (local.get $i) (local.get $j))
          (then
            (local.set $pi (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))))
            (local.set $pj (i32.add (local.get $buf) (i32.shl (local.get $j) (i32.const 3))))
            (local.set $re_i (f32.load (local.get $pi)))
            (local.set $im_i (f32.load offset=4 (local.get $pi)))
            (f32.store (local.get $pi) (f32.load (local.get $pj)))
            (f32.store offset=4 (local.get $pi) (f32.load offset=4 (local.get $pj)))
            (f32.store (local.get $pj) (local.get $re_i))
            (f32.store offset=4 (local.get $pj) (local.get $im_i))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; In-place Iterative Cooley-Tukey Radix-2 DIT FFT
  ;;   buf: base byte offset of N interleaved (re, im) f32 complex numbers
  ;;   n: power-of-two transform length (<= 4096)
  ;;   inverse: 0 for forward DFT, 1 for inverse DFT (conjugate twiddles + 1/N)
  ;; --------------------------------------------------------------------------
  (func $fft_radix2 (param $buf i32) (param $n i32) (param $inverse i32)
    (local $len i32)
    (local $half i32)
    (local $tw_step i32)
    (local $block_start i32)
    (local $k i32)
    (local $tw_idx i32)
    (local $tw_addr i32)
    (local $u_addr i32)
    (local $v_addr i32)
    (local $w_re f32)
    (local $w_im f32)
    (local $u_re f32)
    (local $u_im f32)
    (local $v_re f32)
    (local $v_im f32)
    (local $t_re f32)
    (local $t_im f32)
    (local $inv_n f32)
    (local $i i32)
    (local $p i32)

    ;; Step 1: Bit-reversal permutation
    (call $bit_reverse_permute (local.get $buf) (local.get $n))

    ;; Step 2: Butterfly stages for len = 2, 4, 8, ..., N
    (local.set $len (i32.const 2))
    (block $stages_done
      (loop $stage_loop
        (br_if $stages_done (i32.gt_u (local.get $len) (local.get $n)))
        (local.set $half (i32.shr_u (local.get $len) (i32.const 1)))
        (local.set $tw_step (i32.div_u (local.get $n) (local.get $len)))

        (local.set $block_start (i32.const 0))
        (block $blocks_done
          (loop $block_loop
            (br_if $blocks_done (i32.ge_u (local.get $block_start) (local.get $n)))

            (local.set $k (i32.const 0))
            (local.set $tw_idx (i32.const 0))
            (block $bfly_done
              (loop $bfly_loop
                (br_if $bfly_done (i32.ge_u (local.get $k) (local.get $half)))

                ;; Load twiddle factor W_N^(tw_idx)
                (local.set $tw_addr (i32.add (global.get $TWIDDLE_LUT) (i32.shl (local.get $tw_idx) (i32.const 3))))
                (local.set $w_re (f32.load (local.get $tw_addr)))
                (local.set $w_im (f32.load offset=4 (local.get $tw_addr)))
                (if (local.get $inverse)
                  (then (local.set $w_im (f32.neg (local.get $w_im))))
                )

                ;; Load butterfly operands u = buf[block_start + k], v = buf[block_start + k + half]
                (local.set $u_addr
                  (i32.add (local.get $buf) (i32.shl (i32.add (local.get $block_start) (local.get $k)) (i32.const 3)))
                )
                (local.set $v_addr
                  (i32.add (local.get $u_addr) (i32.shl (local.get $half) (i32.const 3)))
                )

                (local.set $u_re (f32.load (local.get $u_addr)))
                (local.set $u_im (f32.load offset=4 (local.get $u_addr)))
                (local.set $v_re (f32.load (local.get $v_addr)))
                (local.set $v_im (f32.load offset=4 (local.get $v_addr)))

                ;; t = w * v
                (local.set $t_re
                  (f32.sub
                    (f32.mul (local.get $w_re) (local.get $v_re))
                    (f32.mul (local.get $w_im) (local.get $v_im))
                  )
                )
                (local.set $t_im
                  (f32.add
                    (f32.mul (local.get $w_re) (local.get $v_im))
                    (f32.mul (local.get $w_im) (local.get $v_re))
                  )
                )

                ;; Store u' = u + t, v' = u - t
                (f32.store (local.get $u_addr) (f32.add (local.get $u_re) (local.get $t_re)))
                (f32.store offset=4 (local.get $u_addr) (f32.add (local.get $u_im) (local.get $t_im)))
                (f32.store (local.get $v_addr) (f32.sub (local.get $u_re) (local.get $t_re)))
                (f32.store offset=4 (local.get $v_addr) (f32.sub (local.get $u_im) (local.get $t_im)))

                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (local.set $tw_idx (i32.add (local.get $tw_idx) (local.get $tw_step)))
                (br $bfly_loop)
              )
            )

            (local.set $block_start (i32.add (local.get $block_start) (local.get $len)))
            (br $block_loop)
          )
        )

        (local.set $len (i32.shl (local.get $len) (i32.const 1)))
        (br $stage_loop)
      )
    )

    ;; Step 3: Normalize by 1/N for inverse transform
    (if (local.get $inverse)
      (then
        (local.set $inv_n (f32.div (f32.const 1.0) (f32.convert_i32_u (local.get $n))))
        (local.set $i (i32.const 0))
        (block $norm_done
          (loop $norm_loop
            (br_if $norm_done (i32.ge_u (local.get $i) (local.get $n)))
            (local.set $p (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))))
            (f32.store (local.get $p) (f32.mul (f32.load (local.get $p)) (local.get $inv_n)))
            (f32.store offset=4 (local.get $p) (f32.mul (f32.load offset=4 (local.get $p)) (local.get $inv_n)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $norm_loop)
          )
        )
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Copy complex buffer (n complex f32 samples = n * 8 bytes)
  ;; --------------------------------------------------------------------------
  (func $copy_complex (param $dst i32) (param $src i32) (param $n i32)
    (local $i i32)
    (local $off i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i32.shl (local.get $i) (i32.const 3)))
        (i64.store (i32.add (local.get $dst) (local.get $off))
                   (i64.load (i32.add (local.get $src) (local.get $off))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Synthesize multi-tone windowed complex audio signal with chirp & noise
  ;; --------------------------------------------------------------------------
  (func $synth_audio_frame (param $buf i32) (param $n i32) (param $frame_idx i32)
    (local $i i32)
    (local $rng i32)
    (local $inv_n f64)
    (local $t f64)
    (local $phase_base f64)
    (local $f1 f64)
    (local $f2 f64)
    (local $f3 f64)
    (local $chirp f64)
    (local $noise f64)
    (local $re f64)
    (local $im f64)
    (local $win f64)
    (local $p i32)

    (local.set $rng (i32.add (i32.mul (local.get $frame_idx) (i32.const 2654435761)) (i32.const 0x13579bdf)))
    (local.set $inv_n (f64.div (f64.const 1.0) (f64.convert_i32_u (local.get $n))))
    (local.set $phase_base (f64.mul (f64.convert_i32_u (local.get $frame_idx)) (f64.const 0.37)))
    ;; Harmonic frequencies (bins 13, 47, 119 shifted slightly per frame)
    (local.set $f1 (f64.mul (global.get $TWO_PI) (f64.add (f64.const 13.0) (f64.mul (f64.convert_i32_u (local.get $frame_idx)) (f64.const 1.5)))))
    (local.set $f2 (f64.mul (global.get $TWO_PI) (f64.add (f64.const 47.0) (f64.mul (f64.convert_i32_u (local.get $frame_idx)) (f64.const 3.0)))))
    (local.set $f3 (f64.mul (global.get $TWO_PI) (f64.const 119.0)))

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $t (f64.mul (f64.convert_i32_u (local.get $i)) (local.get $inv_n)))
        ;; LCG noise in [-0.04, 0.04]
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (local.set $noise
          (f64.mul
            (f64.sub (f64.div (f64.convert_i32_u (i32.shr_u (local.get $rng) (i32.const 8))) (f64.const 8388608.0)) (f64.const 1.0))
            (f64.const 0.04)
          )
        )
        ;; Linear FM chirp phase: 2*pi * 32 * t^2
        (local.set $chirp (f64.mul (f64.mul (global.get $TWO_PI) (f64.const 32.0)) (f64.mul (local.get $t) (local.get $t))))

        (local.set $re
          (f64.add
            (f64.add
              (f64.mul (f64.const 1.0) (call $cos_f64 (f64.add (f64.mul (local.get $f1) (local.get $t)) (local.get $phase_base))))
              (f64.mul (f64.const 0.55) (call $sin_f64 (f64.mul (local.get $f2) (local.get $t))))
            )
            (f64.add
              (f64.mul (f64.const 0.30) (call $cos_f64 (f64.add (f64.mul (local.get $f3) (local.get $t)) (local.get $chirp))))
              (local.get $noise)
            )
          )
        )
        (local.set $im
          (f64.add
            (f64.mul (f64.const 0.40) (call $sin_f64 (f64.add (f64.mul (local.get $f1) (local.get $t)) (local.get $phase_base))))
            (f64.mul (f64.const 0.25) (call $cos_f64 (f64.sub (f64.mul (local.get $f2) (local.get $t)) (local.get $chirp))))
          )
        )

        ;; Apply Hann window
        (local.set $win (f64.promote_f32 (f32.load (i32.add (global.get $WINDOW_LUT) (i32.shl (local.get $i) (i32.const 2))))))
        (local.set $p (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))))
        (f32.store (local.get $p) (f32.demote_f64 (f64.mul (local.get $re) (local.get $win))))
        (f32.store offset=4 (local.get $p) (f32.demote_f64 (f64.mul (local.get $im) (local.get $win))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Build windowed-sinc FIR low-pass filter impulse response in time domain,
  ;; zero-padded to N, then FFT to frequency domain in $BUF_C.
  ;; Cutoff fc = 0.125 (cycles/sample), M = 64 taps.
  ;; --------------------------------------------------------------------------
  (func $build_lowpass_spectrum (param $buf i32) (param $n i32)
    (local $i i32)
    (local $p i32)
    (local $m_half f64)
    (local $x f64)
    (local $h f64)
    (local $w f64)
    (local $sum f64)
    (local $inv_sum f32)

    ;; Zero entire complex buffer first
    (local.set $i (i32.const 0))
    (block $z_done
      (loop $z_loop
        (br_if $z_done (i32.ge_u (local.get $i) (local.get $n)))
        (i64.store (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))) (i64.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $z_loop)
      )
    )

    ;; Generate 65-tap windowed-sinc kernel
    (local.set $m_half (f64.const 32.0))
    (local.set $sum (f64.const 0.0))
    (local.set $i (i32.const 0))
    (block $k_done
      (loop $k_loop
        (br_if $k_done (i32.gt_u (local.get $i) (i32.const 64)))
        (local.set $x (f64.sub (f64.convert_i32_u (local.get $i)) (local.get $m_half)))
        (if (f64.eq (local.get $x) (f64.const 0.0))
          (then (local.set $h (f64.const 0.25)))
          (else
            (local.set $h
              (f64.div
                (call $sin_f64 (f64.mul (f64.const 0.78539816339744830962) (local.get $x)))
                (f64.mul (global.get $PI) (local.get $x))
              )
            )
          )
        )
        ;; Hamming window: 0.54 - 0.46 * cos(2*pi*i / 64)
        (local.set $w
          (f64.sub
            (f64.const 0.54)
            (f64.mul (f64.const 0.46) (call $cos_f64 (f64.mul (global.get $TWO_PI) (f64.div (f64.convert_i32_u (local.get $i)) (f64.const 64.0)))))
          )
        )
        (local.set $h (f64.mul (local.get $h) (local.get $w)))
        (local.set $sum (f64.add (local.get $sum) (local.get $h)))
        (f32.store (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))) (f32.demote_f64 (local.get $h)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $k_loop)
      )
    )

    ;; Normalize DC gain to 1.0
    (local.set $inv_sum (f32.demote_f64 (f64.div (f64.const 1.0) (local.get $sum))))
    (local.set $i (i32.const 0))
    (block $n_done
      (loop $n_loop
        (br_if $n_done (i32.gt_u (local.get $i) (i32.const 64)))
        (local.set $p (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))))
        (f32.store (local.get $p) (f32.mul (f32.load (local.get $p)) (local.get $inv_sum)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $n_loop)
      )
    )

    ;; Transform impulse response into frequency domain
    (call $fft_radix2 (local.get $buf) (local.get $n) (i32.const 0))
  )

  ;; --------------------------------------------------------------------------
  ;; Frequency-domain pointwise complex multiplication: dst[k] *= ker[k]
  ;; --------------------------------------------------------------------------
  (func $complex_pointwise_mul (param $dst i32) (param $ker i32) (param $n i32)
    (local $i i32)
    (local $pd i32)
    (local $pk i32)
    (local $ar f32)
    (local $ai f32)
    (local $br f32)
    (local $bi f32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $pd (i32.add (local.get $dst) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $pk (i32.add (local.get $ker) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $ar (f32.load (local.get $pd)))
        (local.set $ai (f32.load offset=4 (local.get $pd)))
        (local.set $br (f32.load (local.get $pk)))
        (local.set $bi (f32.load offset=4 (local.get $pk)))
        (f32.store (local.get $pd) (f32.sub (f32.mul (local.get $ar) (local.get $br)) (f32.mul (local.get $ai) (local.get $bi))))
        (f32.store offset=4 (local.get $pd) (f32.add (f32.mul (local.get $ar) (local.get $bi)) (f32.mul (local.get $ai) (local.get $br))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Compute power spectrum, peak bin, spectral centroid, and deterministic hash
  ;; --------------------------------------------------------------------------
  (func $spectral_features_hash (param $buf i32) (param $n i32) (param $acc i64) (result i64)
    (local $i i32)
    (local $p i32)
    (local $re f32)
    (local $im f32)
    (local $pwr f32)
    (local $max_pwr f32)
    (local $peak_bin i32)
    (local $total_pwr f64)
    (local $weighted_bin f64)
    (local $re_bits i32)
    (local $im_bits i32)
    (local $pair i64)

    (local.set $max_pwr (f32.const -1.0))
    (local.set $peak_bin (i32.const 0))
    (local.set $total_pwr (f64.const 0.0))
    (local.set $weighted_bin (f64.const 0.0))

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $p (i32.add (local.get $buf) (i32.shl (local.get $i) (i32.const 3))))
        ;; Canonicalize -0.0 to +0.0 via + 0.0
        (local.set $re (f32.add (f32.load (local.get $p)) (f32.const 0.0)))
        (local.set $im (f32.add (f32.load offset=4 (local.get $p)) (f32.const 0.0)))
        (local.set $pwr (f32.add (f32.mul (local.get $re) (local.get $re)) (f32.mul (local.get $im) (local.get $im))))
        (f32.store (i32.add (global.get $POWER_BUF) (i32.shl (local.get $i) (i32.const 2))) (local.get $pwr))

        (if (f32.gt (local.get $pwr) (local.get $max_pwr))
          (then
            (local.set $max_pwr (local.get $pwr))
            (local.set $peak_bin (local.get $i))
          )
        )

        (local.set $total_pwr (f64.add (local.get $total_pwr) (f64.promote_f32 (local.get $pwr))))
        (local.set $weighted_bin
          (f64.add (local.get $weighted_bin) (f64.mul (f64.convert_i32_u (local.get $i)) (f64.promote_f32 (local.get $pwr))))
        )

        ;; Mix quantized bit representation of every 4th bin into hash
        (if (i32.eqz (i32.and (local.get $i) (i32.const 3)))
          (then
            (local.set $re_bits (i32.reinterpret_f32 (local.get $re)))
            (local.set $im_bits (i32.reinterpret_f32 (local.get $im)))
            (local.set $pair
              (i64.or
                (i64.shl (i64.extend_i32_u (local.get $re_bits)) (i64.const 32))
                (i64.extend_i32_u (local.get $im_bits))
              )
            )
            (local.set $acc (call $mix64 (local.get $acc) (local.get $pair)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )

    ;; Fold peak bin and spectral centroid into checksum
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $peak_bin))))
    (if (f64.gt (local.get $total_pwr) (f64.const 1.0e-12))
      (then
        (local.set $acc
          (call $mix64
            (local.get $acc)
            (i64.reinterpret_f64 (f64.add (f64.div (local.get $weighted_bin) (local.get $total_pwr)) (f64.const 0.0)))
          )
        )
      )
    )
    (local.get $acc)
  )

  ;; --------------------------------------------------------------------------
  ;; Verify round-trip FFT -> IFFT fidelity against reference buffer
  ;; Returns 1 if max absolute error < 1e-4, else 0; also mixes error into hash
  ;; --------------------------------------------------------------------------
  (func $verify_roundtrip (param $orig i32) (param $rec i32) (param $n i32) (param $acc i64) (result i64)
    (local $i i32)
    (local $po i32)
    (local $pr i32)
    (local $dr f32)
    (local $di f32)
    (local $max_err f32)
    (local $ok i64)

    (local.set $max_err (f32.const 0.0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $po (i32.add (local.get $orig) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $pr (i32.add (local.get $rec) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $dr (f32.abs (f32.sub (f32.load (local.get $po)) (f32.load (local.get $pr)))))
        (local.set $di (f32.abs (f32.sub (f32.load offset=4 (local.get $po)) (f32.load offset=4 (local.get $pr)))))
        (if (f32.gt (local.get $dr) (local.get $max_err)) (then (local.set $max_err (local.get $dr))))
        (if (f32.gt (local.get $di) (local.get $max_err)) (then (local.set $max_err (local.get $di))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (local.set $ok (select (i64.const 0x55AA55AA) (i64.const 0xDEAD0000) (f32.lt (local.get $max_err) (f32.const 1.0e-4))))
    (call $mix64
      (call $mix64 (local.get $acc) (local.get $ok))
      (i64.extend_i32_u (i32.reinterpret_f32 (f32.add (local.get $max_err) (f32.const 0.0))))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Run full FFT + IFFT round-trip & frequency-domain convolution for size N
  ;; --------------------------------------------------------------------------
  (func $run_size_suite (param $n i32) (param $frames i32) (param $acc i64) (result i64)
    (local $f i32)

    ;; Precompute tables for size N in linear memory
    (call $build_twiddle_lut (local.get $n))
    (call $build_bitrev_lut (local.get $n))
    (call $build_hann_window (local.get $n))

    ;; Build low-pass FIR filter spectrum in BUF_C
    (call $build_lowpass_spectrum (global.get $BUF_C) (local.get $n))

    (local.set $f (i32.const 0))
    (block $frames_done
      (loop $frame_loop
        (br_if $frames_done (i32.ge_u (local.get $f) (local.get $frames)))

        ;; Synthesize frame into BUF_A and keep clean backup in BUF_B
        (call $synth_audio_frame (global.get $BUF_A) (local.get $n) (local.get $f))
        (call $copy_complex (global.get $BUF_B) (global.get $BUF_A) (local.get $n))

        ;; Forward FFT in-place on BUF_A
        (call $fft_radix2 (global.get $BUF_A) (local.get $n) (i32.const 0))
        (local.set $acc (call $spectral_features_hash (global.get $BUF_A) (local.get $n) (local.get $acc)))

        ;; Exact round-trip check on even frames
        (if (i32.eqz (i32.and (local.get $f) (i32.const 1)))
          (then
            (call $fft_radix2 (global.get $BUF_A) (local.get $n) (i32.const 1))
            (local.set $acc (call $verify_roundtrip (global.get $BUF_B) (global.get $BUF_A) (local.get $n) (local.get $acc)))
          )
          (else
            ;; Odd frames: frequency-domain low-pass convolution -> inverse FFT
            (call $complex_pointwise_mul (global.get $BUF_A) (global.get $BUF_C) (local.get $n))
            (call $fft_radix2 (global.get $BUF_A) (local.get $n) (i32.const 1))
            (local.set $acc (call $spectral_features_hash (global.get $BUF_A) (local.get $n) (local.get $acc)))
          )
        )

        (local.set $f (i32.add (local.get $f) (i32.const 1)))
        (br $frame_loop)
      )
    )
    (local.get $acc)
  )

  ;; --------------------------------------------------------------------------
  ;; Benchmark entry point: pure, idempotent, zero imports, returns u64
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local.set $acc (i64.const 0xcbf29ce484222325))
    ;; Multi-scale power-of-two radix-2 FFT suite: N = 256, 512, 1024, 2048, 4096
    (local.set $acc (call $run_size_suite (i32.const 256) (i32.const 8) (local.get $acc)))
    (local.set $acc (call $run_size_suite (i32.const 512) (i32.const 6) (local.get $acc)))
    (local.set $acc (call $run_size_suite (i32.const 1024) (i32.const 6) (local.get $acc)))
    (local.set $acc (call $run_size_suite (i32.const 2048) (i32.const 4) (local.get $acc)))
    (local.set $acc (call $run_size_suite (i32.const 4096) (i32.const 4) (local.get $acc)))
    (local.get $acc)
  )
)

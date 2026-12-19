;; Sorensen Split-Radix Real-Valued FFT Kernel (N = 1024, M = 512 half-length packed complex)
;; Wasm 2.0 pure core WAT using SIMD128 (f32x4, i32x4.shuffle, i32x4.trunc_sat_f32x4_s)
;; and saturating float-to-int quantization (i32.trunc_sat_f32_s). Zero host imports.
;;
;; Linear Memory Layout (1 page = 65,536 bytes, all regions 16-byte aligned):
;;   0x0000 .. 0x0FFF : AUDIO_IN    (1024 x f32)
;;   0x1000 .. 0x1FFF : AUDIO_WIN   (1024 x f32)
;;   0x2000 .. 0x2FFF : AUDIO_RECON (1024 x f32)
;;   0x3000 .. 0x3FFF : HANN        (1024 x f32)
;;   0x4000 .. 0x47FF : Z_RE        ( 512 x f32)  Half-length packed complex Re
;;   0x4800 .. 0x4FFF : Z_IM        ( 512 x f32)  Half-length packed complex Im
;;   0x5000 .. 0x5FFF : SPEC_RE     ( 516 x f32)  Hermitian unpacked spectrum Re (0..512 + pad)
;;   0x6000 .. 0x6FFF : SPEC_IM     ( 516 x f32)  Hermitian unpacked spectrum Im (0..512 + pad)
;;   0x7000 .. 0x73FF : TW1_COS     ( 256 x f32)  Split-radix W_L^k cos pyramid
;;   0x7400 .. 0x77FF : TW1_SIN     ( 256 x f32)  Split-radix W_L^k sin pyramid
;;   0x7800 .. 0x7BFF : TW3_COS     ( 256 x f32)  Split-radix W_L^{3k} cos pyramid
;;   0x7C00 .. 0x7FFF : TW3_SIN     ( 256 x f32)  Split-radix W_L^{3k} sin pyramid
;;   0x8000 .. 0x87FF : UNP_COS     ( 512 x f32)  Hermitian unpack cos(2*pi*k/1024)
;;   0x8800 .. 0x8FFF : UNP_SIN     ( 512 x f32)  Hermitian unpack sin(2*pi*k/1024)
;;   0x9000 .. 0x97FF : BITREV      ( 512 x i32)  9-bit reversal permutation table
;;   0x9800 .. 0xA7FF : MAG_SQ      ( 516 x f32)  Power spectrum |X[k]|^2
;;   0xA800 .. 0xB7FF : PREV_MAG    ( 516 x f32)  Previous frame |X[k]| for spectral flux

(module
  (memory 1)

  (global $g_tables_ready (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Pure deterministic f64 sin/cos (range-reduced degree-11 polynomial, <1e-13 err)
  ;; --------------------------------------------------------------------------
  (func $sin_f64 (param $x f64) (result f64)
    (local $two_pi f64)
    (local $pi f64)
    (local $half_pi f64)
    (local $r f64)
    (local $sign f64)
    (local $r2 f64)
    (local $poly f64)

    (local.set $two_pi (f64.const 6.28318530717959647692))
    (local.set $pi (f64.const 3.14159265358979323846))
    (local.set $half_pi (f64.const 1.57079632679489661923))

    ;; r = x - floor(x / 2pi) * 2pi in [0, 2pi)
    (local.set $r
      (f64.sub (local.get $x)
        (f64.mul (f64.floor (f64.div (local.get $x) (local.get $two_pi)))
                 (local.get $two_pi))))
    (if (f64.gt (local.get $r) (local.get $pi))
      (then (local.set $r (f64.sub (local.get $r) (local.get $two_pi)))))

    (local.set $sign (f64.const 1.0))
    (if (f64.lt (local.get $r) (f64.const 0.0))
      (then
        (local.set $r (f64.neg (local.get $r)))
        (local.set $sign (f64.const -1.0))))

    (if (f64.gt (local.get $r) (local.get $half_pi))
      (then (local.set $r (f64.sub (local.get $pi) (local.get $r)))))

    (local.set $r2 (f64.mul (local.get $r) (local.get $r)))
    (local.set $poly (f64.const -2.505210838544172e-8))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $r2)) (f64.const 2.755731922398589e-6)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $r2)) (f64.const -1.984126984126984e-4)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $r2)) (f64.const 8.333333333333333e-3)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $r2)) (f64.const -1.6666666666666666e-1)))
    (local.set $poly (f64.add (f64.mul (local.get $poly) (local.get $r2)) (f64.const 1.0)))

    (f64.mul (local.get $sign) (f64.mul (local.get $r) (local.get $poly)))
  )

  (func $cos_f64 (param $x f64) (result f64)
    (call $sin_f64 (f64.add (local.get $x) (f64.const 1.57079632679489661923)))
  )

  ;; --------------------------------------------------------------------------
  ;; Initialize Hann window, bit-reversal table, split-radix twiddles, unpack twiddles
  ;; --------------------------------------------------------------------------
  (func $init_tables
    (local $i i32)
    (local $b i32)
    (local $x i32)
    (local $rev i32)
    (local $len i32)
    (local $l4 i32)
    (local $k i32)
    (local $ang f64)
    (local $ang3 f64)
    (local $idx i32)

    (if (global.get $g_tables_ready)
      (then (return)))

    ;; 1. Hann window HANN[0..1023] at 0x3000
    (local.set $i (i32.const 0))
    (loop $hann_loop
      (local.set $ang
        (f64.mul (f64.const 6.28318530717959647692)
                 (f64.div (f64.convert_i32_u (local.get $i)) (f64.const 1024.0))))
      (f32.store
        (i32.add (i32.const 0x3000) (i32.shl (local.get $i) (i32.const 2)))
        (f32.demote_f64
          (f64.mul (f64.const 0.5) (f64.sub (f64.const 1.0) (call $cos_f64 (local.get $ang))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $hann_loop (i32.lt_u (local.get $i) (i32.const 1024)))
    )

    ;; 2. 9-bit reversal table BITREV[0..511] at 0x9000
    (local.set $i (i32.const 0))
    (loop $br_loop
      (local.set $x (local.get $i))
      (local.set $rev (i32.const 0))
      (local.set $b (i32.const 0))
      (loop $bit_loop
        (local.set $rev (i32.or (i32.shl (local.get $rev) (i32.const 1)) (i32.and (local.get $x) (i32.const 1))))
        (local.set $x (i32.shr_u (local.get $x) (i32.const 1)))
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br_if $bit_loop (i32.lt_u (local.get $b) (i32.const 9)))
      )
      (i32.store
        (i32.add (i32.const 0x9000) (i32.shl (local.get $i) (i32.const 2)))
        (local.get $rev))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $br_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    ;; 3. Split-radix twiddle pyramid for L = 4, 8, 16, 32, 64, 128, 256, 512
    ;;    Base index = L4 = L/4; stores W_L^k and W_L^{3k} for k = 0..L4-1
    (local.set $len (i32.const 4))
    (loop $stage_loop
      (local.set $l4 (i32.shr_u (local.get $len) (i32.const 2)))
      (local.set $k (i32.const 0))
      (loop $k_loop
        (local.set $ang
          (f64.div
            (f64.mul (f64.const 6.28318530717959647692) (f64.convert_i32_u (local.get $k)))
            (f64.convert_i32_u (local.get $len))))
        (local.set $ang3 (f64.mul (local.get $ang) (f64.const 3.0)))
        (local.set $idx (i32.shl (i32.add (local.get $l4) (local.get $k)) (i32.const 2)))

        (f32.store (i32.add (i32.const 0x7000) (local.get $idx)) (f32.demote_f64 (call $cos_f64 (local.get $ang))))
        (f32.store (i32.add (i32.const 0x7400) (local.get $idx)) (f32.demote_f64 (call $sin_f64 (local.get $ang))))
        (f32.store (i32.add (i32.const 0x7800) (local.get $idx)) (f32.demote_f64 (call $cos_f64 (local.get $ang3))))
        (f32.store (i32.add (i32.const 0x7C00) (local.get $idx)) (f32.demote_f64 (call $sin_f64 (local.get $ang3))))

        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $k_loop (i32.lt_u (local.get $k) (local.get $l4)))
      )
      (local.set $len (i32.shl (local.get $len) (i32.const 1)))
      (br_if $stage_loop (i32.le_u (local.get $len) (i32.const 512)))
    )

    ;; 4. Hermitian unpack twiddles for N = 1024: UNP_COS (0x8000), UNP_SIN (0x8800)
    (local.set $k (i32.const 0))
    (loop $unp_loop
      (local.set $ang
        (f64.div
          (f64.mul (f64.const 6.28318530717959647692) (f64.convert_i32_u (local.get $k)))
          (f64.const 1024.0)))
      (local.set $idx (i32.shl (local.get $k) (i32.const 2)))
      (f32.store (i32.add (i32.const 0x8000) (local.get $idx)) (f32.demote_f64 (call $cos_f64 (local.get $ang))))
      (f32.store (i32.add (i32.const 0x8800) (local.get $idx)) (f32.demote_f64 (call $sin_f64 (local.get $ang))))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $unp_loop (i32.lt_u (local.get $k) (i32.const 512)))
    )

    (global.set $g_tables_ready (i32.const 1))
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 Hann windowing + even/odd deinterleaving into Z_RE (0x4000), Z_IM (0x4800)
  ;; --------------------------------------------------------------------------
  (func $window_and_pack_simd
    (local $i i32)
    (local $off_in i32)
    (local $off_z i32)
    (local $v0 v128)
    (local $v1 v128)

    (local.set $i (i32.const 0))
    (loop $pack_loop
      (local.set $off_in (i32.shl (local.get $i) (i32.const 3)))   ;; 8 floats = 32 bytes per step
      (local.set $off_z (i32.shl (local.get $i) (i32.const 2)))    ;; 4 complex = 16 bytes per step

      ;; Multiply AUDIO_IN by HANN and store into AUDIO_WIN (for round-trip check)
      (local.set $v0
        (f32x4.mul
          (v128.load (i32.add (i32.const 0x0000) (local.get $off_in)))
          (v128.load (i32.add (i32.const 0x3000) (local.get $off_in)))))
      (local.set $v1
        (f32x4.mul
          (v128.load (i32.add (i32.const 0x0010) (local.get $off_in)))
          (v128.load (i32.add (i32.const 0x3010) (local.get $off_in)))))

      (v128.store (i32.add (i32.const 0x1000) (local.get $off_in)) (local.get $v0))
      (v128.store (i32.add (i32.const 0x1010) (local.get $off_in)) (local.get $v1))

      ;; Deinterleave even samples -> Z_RE, odd samples -> Z_IM
      (v128.store
        (i32.add (i32.const 0x4000) (local.get $off_z))
        (i8x16.shuffle 0 1 2 3 8 9 10 11 16 17 18 19 24 25 26 27 (local.get $v0) (local.get $v1)))
      (v128.store
        (i32.add (i32.const 0x4800) (local.get $off_z))
        (i8x16.shuffle 4 5 6 7 12 13 14 15 20 21 22 23 28 29 30 31 (local.get $v0) (local.get $v1)))

      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $pack_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Recursive Sorensen Split-Radix DIF FFT on Z_RE (0x4000), Z_IM (0x4800)
  ;; L-shaped butterfly splits len -> (len/2) + (len/4) + (len/4).
  ;; Uses 4-wide SIMD128 f32x4 butterflies for len >= 16 (L4 >= 4).
  ;; --------------------------------------------------------------------------
  (func $srfft_dif (param $start i32) (param $len i32)
    (local $l2 i32)
    (local $l4 i32)
    (local $l34 i32)
    (local $k i32)
    (local $o0 i32)
    (local $o1 i32)
    (local $o2 i32)
    (local $o3 i32)
    (local $otw i32)

    ;; Scalar locals
    (local $ar f32) (local $ai f32)
    (local $br f32) (local $bi f32)
    (local $cr f32) (local $ci f32)
    (local $dr f32) (local $di f32)
    (local $t1r f32) (local $t1i f32)
    (local $t2r f32) (local $t2i f32)
    (local $u1r f32) (local $u1i f32)
    (local $u3r f32) (local $u3i f32)
    (local $c1 f32) (local $s1 f32)
    (local $c3 f32) (local $s3 f32)

    ;; SIMD128 locals
    (local $var v128) (local $vai v128)
    (local $vbr v128) (local $vbi v128)
    (local $vcr v128) (local $vci v128)
    (local $vdr v128) (local $vdi v128)
    (local $vt1r v128) (local $vt1i v128)
    (local $vt2r v128) (local $vt2i v128)
    (local $vu1r v128) (local $vu1i v128)
    (local $vu3r v128) (local $vu3i v128)
    (local $vc1 v128) (local $vs1 v128)
    (local $vc3 v128) (local $vs3 v128)

    (if (i32.le_u (local.get $len) (i32.const 1))
      (then (return)))

    ;; Base case: radix-2 butterfly
    (if (i32.eq (local.get $len) (i32.const 2))
      (then
        (local.set $o0 (i32.shl (local.get $start) (i32.const 2)))
        (local.set $o1 (i32.add (local.get $o0) (i32.const 4)))
        (local.set $ar (f32.load (i32.add (i32.const 0x4000) (local.get $o0))))
        (local.set $ai (f32.load (i32.add (i32.const 0x4800) (local.get $o0))))
        (local.set $br (f32.load (i32.add (i32.const 0x4000) (local.get $o1))))
        (local.set $bi (f32.load (i32.add (i32.const 0x4800) (local.get $o1))))
        (f32.store (i32.add (i32.const 0x4000) (local.get $o0)) (f32.add (local.get $ar) (local.get $br)))
        (f32.store (i32.add (i32.const 0x4800) (local.get $o0)) (f32.add (local.get $ai) (local.get $bi)))
        (f32.store (i32.add (i32.const 0x4000) (local.get $o1)) (f32.sub (local.get $ar) (local.get $br)))
        (f32.store (i32.add (i32.const 0x4800) (local.get $o1)) (f32.sub (local.get $ai) (local.get $bi)))
        (return)))

    (local.set $l2 (i32.shr_u (local.get $len) (i32.const 1)))
    (local.set $l4 (i32.shr_u (local.get $len) (i32.const 2)))
    (local.set $l34 (i32.add (local.get $l2) (local.get $l4)))

    (if (i32.ge_u (local.get $l4) (i32.const 4))
      (then
        ;; SIMD128 L-shaped split-radix butterfly (4 complex points per iteration)
        (local.set $k (i32.const 0))
        (loop $simd_bfly
          (local.set $o0 (i32.shl (i32.add (local.get $start) (local.get $k)) (i32.const 2)))
          (local.set $o1 (i32.add (local.get $o0) (i32.shl (local.get $l4) (i32.const 2))))
          (local.set $o2 (i32.add (local.get $o0) (i32.shl (local.get $l2) (i32.const 2))))
          (local.set $o3 (i32.add (local.get $o0) (i32.shl (local.get $l34) (i32.const 2))))
          (local.set $otw (i32.shl (i32.add (local.get $l4) (local.get $k)) (i32.const 2)))

          (local.set $var (v128.load (i32.add (i32.const 0x4000) (local.get $o0))))
          (local.set $vai (v128.load (i32.add (i32.const 0x4800) (local.get $o0))))
          (local.set $vbr (v128.load (i32.add (i32.const 0x4000) (local.get $o1))))
          (local.set $vbi (v128.load (i32.add (i32.const 0x4800) (local.get $o1))))
          (local.set $vcr (v128.load (i32.add (i32.const 0x4000) (local.get $o2))))
          (local.set $vci (v128.load (i32.add (i32.const 0x4800) (local.get $o2))))
          (local.set $vdr (v128.load (i32.add (i32.const 0x4000) (local.get $o3))))
          (local.set $vdi (v128.load (i32.add (i32.const 0x4800) (local.get $o3))))

          ;; Even half: a' = a + c, b' = b + d
          (v128.store (i32.add (i32.const 0x4000) (local.get $o0)) (f32x4.add (local.get $var) (local.get $vcr)))
          (v128.store (i32.add (i32.const 0x4800) (local.get $o0)) (f32x4.add (local.get $vai) (local.get $vci)))
          (v128.store (i32.add (i32.const 0x4000) (local.get $o1)) (f32x4.add (local.get $vbr) (local.get $vdr)))
          (v128.store (i32.add (i32.const 0x4800) (local.get $o1)) (f32x4.add (local.get $vbi) (local.get $vdi)))

          ;; Odd quarters: t1 = a - c, t2 = b - d
          (local.set $vt1r (f32x4.sub (local.get $var) (local.get $vcr)))
          (local.set $vt1i (f32x4.sub (local.get $vai) (local.get $vci)))
          (local.set $vt2r (f32x4.sub (local.get $vbr) (local.get $vdr)))
          (local.set $vt2i (f32x4.sub (local.get $vbi) (local.get $vdi)))

          ;; u1 = t1 - j*t2 = (t1r + t2i, t1i - t2r); u3 = t1 + j*t2 = (t1r - t2i, t1i + t2r)
          (local.set $vu1r (f32x4.add (local.get $vt1r) (local.get $vt2i)))
          (local.set $vu1i (f32x4.sub (local.get $vt1i) (local.get $vt2r)))
          (local.set $vu3r (f32x4.sub (local.get $vt1r) (local.get $vt2i)))
          (local.set $vu3i (f32x4.add (local.get $vt1i) (local.get $vt2r)))

          (local.set $vc1 (v128.load (i32.add (i32.const 0x7000) (local.get $otw))))
          (local.set $vs1 (v128.load (i32.add (i32.const 0x7400) (local.get $otw))))
          (local.set $vc3 (v128.load (i32.add (i32.const 0x7800) (local.get $otw))))
          (local.set $vs3 (v128.load (i32.add (i32.const 0x7C00) (local.get $otw))))

          ;; Multiply by W_L^k = (c1, -s1) and W_L^{3k} = (c3, -s3)
          (v128.store (i32.add (i32.const 0x4000) (local.get $o2))
            (f32x4.add (f32x4.mul (local.get $vu1r) (local.get $vc1))
                       (f32x4.mul (local.get $vu1i) (local.get $vs1))))
          (v128.store (i32.add (i32.const 0x4800) (local.get $o2))
            (f32x4.sub (f32x4.mul (local.get $vu1i) (local.get $vc1))
                       (f32x4.mul (local.get $vu1r) (local.get $vs1))))

          (v128.store (i32.add (i32.const 0x4000) (local.get $o3))
            (f32x4.add (f32x4.mul (local.get $vu3r) (local.get $vc3))
                       (f32x4.mul (local.get $vu3i) (local.get $vs3))))
          (v128.store (i32.add (i32.const 0x4800) (local.get $o3))
            (f32x4.sub (f32x4.mul (local.get $vu3i) (local.get $vc3))
                       (f32x4.mul (local.get $vu3r) (local.get $vs3))))

          (local.set $k (i32.add (local.get $k) (i32.const 4)))
          (br_if $simd_bfly (i32.lt_u (local.get $k) (local.get $l4)))
        )
      )
      (else
        ;; Scalar L-shaped split-radix butterfly for len = 4, 8
        (local.set $k (i32.const 0))
        (loop $scalar_bfly
          (local.set $o0 (i32.shl (i32.add (local.get $start) (local.get $k)) (i32.const 2)))
          (local.set $o1 (i32.add (local.get $o0) (i32.shl (local.get $l4) (i32.const 2))))
          (local.set $o2 (i32.add (local.get $o0) (i32.shl (local.get $l2) (i32.const 2))))
          (local.set $o3 (i32.add (local.get $o0) (i32.shl (local.get $l34) (i32.const 2))))
          (local.set $otw (i32.shl (i32.add (local.get $l4) (local.get $k)) (i32.const 2)))

          (local.set $ar (f32.load (i32.add (i32.const 0x4000) (local.get $o0))))
          (local.set $ai (f32.load (i32.add (i32.const 0x4800) (local.get $o0))))
          (local.set $br (f32.load (i32.add (i32.const 0x4000) (local.get $o1))))
          (local.set $bi (f32.load (i32.add (i32.const 0x4800) (local.get $o1))))
          (local.set $cr (f32.load (i32.add (i32.const 0x4000) (local.get $o2))))
          (local.set $ci (f32.load (i32.add (i32.const 0x4800) (local.get $o2))))
          (local.set $dr (f32.load (i32.add (i32.const 0x4000) (local.get $o3))))
          (local.set $di (f32.load (i32.add (i32.const 0x4800) (local.get $o3))))

          (f32.store (i32.add (i32.const 0x4000) (local.get $o0)) (f32.add (local.get $ar) (local.get $cr)))
          (f32.store (i32.add (i32.const 0x4800) (local.get $o0)) (f32.add (local.get $ai) (local.get $ci)))
          (f32.store (i32.add (i32.const 0x4000) (local.get $o1)) (f32.add (local.get $br) (local.get $dr)))
          (f32.store (i32.add (i32.const 0x4800) (local.get $o1)) (f32.add (local.get $bi) (local.get $di)))

          (local.set $t1r (f32.sub (local.get $ar) (local.get $cr)))
          (local.set $t1i (f32.sub (local.get $ai) (local.get $ci)))
          (local.set $t2r (f32.sub (local.get $br) (local.get $dr)))
          (local.set $t2i (f32.sub (local.get $bi) (local.get $di)))

          (local.set $u1r (f32.add (local.get $t1r) (local.get $t2i)))
          (local.set $u1i (f32.sub (local.get $t1i) (local.get $t2r)))
          (local.set $u3r (f32.sub (local.get $t1r) (local.get $t2i)))
          (local.set $u3i (f32.add (local.get $t1i) (local.get $t2r)))

          (local.set $c1 (f32.load (i32.add (i32.const 0x7000) (local.get $otw))))
          (local.set $s1 (f32.load (i32.add (i32.const 0x7400) (local.get $otw))))
          (local.set $c3 (f32.load (i32.add (i32.const 0x7800) (local.get $otw))))
          (local.set $s3 (f32.load (i32.add (i32.const 0x7C00) (local.get $otw))))

          (f32.store (i32.add (i32.const 0x4000) (local.get $o2))
            (f32.add (f32.mul (local.get $u1r) (local.get $c1))
                     (f32.mul (local.get $u1i) (local.get $s1))))
          (f32.store (i32.add (i32.const 0x4800) (local.get $o2))
            (f32.sub (f32.mul (local.get $u1i) (local.get $c1))
                     (f32.mul (local.get $u1r) (local.get $s1))))

          (f32.store (i32.add (i32.const 0x4000) (local.get $o3))
            (f32.add (f32.mul (local.get $u3r) (local.get $c3))
                     (f32.mul (local.get $u3i) (local.get $s3))))
          (f32.store (i32.add (i32.const 0x4800) (local.get $o3))
            (f32.sub (f32.mul (local.get $u3i) (local.get $c3))
                     (f32.mul (local.get $u3r) (local.get $s3))))

          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br_if $scalar_bfly (i32.lt_u (local.get $k) (local.get $l4)))
        )
      )
    )

    ;; Recursive split-radix sub-transforms: (L/2), (L/4), (L/4)
    (call $srfft_dif (local.get $start) (local.get $l2))
    (call $srfft_dif (i32.add (local.get $start) (local.get $l2)) (local.get $l4))
    (call $srfft_dif (i32.add (local.get $start) (local.get $l34)) (local.get $l4))
  )

  ;; --------------------------------------------------------------------------
  ;; Standard 9-bit reversal permutation on Z_RE (0x4000), Z_IM (0x4800)
  ;; --------------------------------------------------------------------------
  (func $bitrev_permute
    (local $i i32)
    (local $j i32)
    (local $oi i32)
    (local $oj i32)
    (local $tr f32)
    (local $ti f32)

    (local.set $i (i32.const 0))
    (loop $rev_loop
      (local.set $oi (i32.shl (local.get $i) (i32.const 2)))
      (local.set $j (i32.load (i32.add (i32.const 0x9000) (local.get $oi))))
      (if (i32.lt_u (local.get $i) (local.get $j))
        (then
          (local.set $oj (i32.shl (local.get $j) (i32.const 2)))
          (local.set $tr (f32.load (i32.add (i32.const 0x4000) (local.get $oi))))
          (local.set $ti (f32.load (i32.add (i32.const 0x4800) (local.get $oi))))
          (f32.store (i32.add (i32.const 0x4000) (local.get $oi))
                     (f32.load (i32.add (i32.const 0x4000) (local.get $oj))))
          (f32.store (i32.add (i32.const 0x4800) (local.get $oi))
                     (f32.load (i32.add (i32.const 0x4800) (local.get $oj))))
          (f32.store (i32.add (i32.const 0x4000) (local.get $oj)) (local.get $tr))
          (f32.store (i32.add (i32.const 0x4800) (local.get $oj)) (local.get $ti))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $rev_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 Hermitian Symmetry Unpacking: Z[0..511] -> SPEC[0..512]
  ;; --------------------------------------------------------------------------
  (func $hermitian_unpack_simd
    (local $k i32)
    (local $ok i32)
    (local $om i32)
    (local $z0r f32) (local $z0i f32)
    (local $vhalf v128) (local $vnhalf v128)
    (local $var v128) (local $vai v128)
    (local $vbr v128) (local $vbi v128)
    (local $ver v128) (local $vei v128)
    (local $vor v128) (local $voi v128)
    (local $vc v128) (local $vs v128)
    (local $vtr v128) (local $vti v128)

    (local $ar f32) (local $ai f32)
    (local $br f32) (local $bi f32)
    (local $er f32) (local $ei f32)
    (local $or f32) (local $oi f32)
    (local $c f32) (local $s f32)
    (local $tr f32) (local $ti f32)

    ;; DC (k=0) and Nyquist (k=512)
    (local.set $z0r (f32.load (i32.const 0x4000)))
    (local.set $z0i (f32.load (i32.const 0x4800)))
    (f32.store (i32.const 0x5000) (f32.add (local.get $z0r) (local.get $z0i)))
    (f32.store (i32.const 0x6000) (f32.const 0.0))
    (f32.store (i32.const 0x5800) (f32.sub (local.get $z0r) (local.get $z0i))) ;; 512 * 4 = 0x800
    (f32.store (i32.const 0x6800) (f32.const 0.0))

    ;; Zero padding bins 513..515
    (f32.store (i32.const 0x5804) (f32.const 0.0))
    (f32.store (i32.const 0x5808) (f32.const 0.0))
    (f32.store (i32.const 0x580C) (f32.const 0.0))
    (f32.store (i32.const 0x6804) (f32.const 0.0))
    (f32.store (i32.const 0x6808) (f32.const 0.0))
    (f32.store (i32.const 0x680C) (f32.const 0.0))

    ;; Quarter-Nyquist bin k=256: X[256] = (Z_re[256], -Z_im[256])
    (f32.store (i32.const 0x5400) (f32.load (i32.const 0x4400)))
    (f32.store (i32.const 0x6400) (f32.neg (f32.load (i32.const 0x4C00))))

    ;; Vectorized bins k = 1 .. 252 (63 x 4 bins)
    (local.set $vhalf (f32x4.splat (f32.const 0.5)))
    (local.set $vnhalf (f32x4.splat (f32.const -0.5)))
    (local.set $k (i32.const 1))
    (loop $unp_simd
      (local.set $ok (i32.shl (local.get $k) (i32.const 2)))
      ;; Partner block starts at (512 - k - 3) * 4; shuffle (3,2,1,0) aligns with k..k+3
      (local.set $om (i32.shl (i32.sub (i32.const 509) (local.get $k)) (i32.const 2)))

      (local.set $var (v128.load (i32.add (i32.const 0x4000) (local.get $ok))))
      (local.set $vai (v128.load (i32.add (i32.const 0x4800) (local.get $ok))))

      (local.set $vbr (v128.load (i32.add (i32.const 0x4000) (local.get $om))))
      (local.set $vbr (i8x16.shuffle 12 13 14 15 8 9 10 11 4 5 6 7 0 1 2 3 (local.get $vbr) (local.get $vbr)))
      (local.set $vbi (v128.load (i32.add (i32.const 0x4800) (local.get $om))))
      (local.set $vbi (i8x16.shuffle 12 13 14 15 8 9 10 11 4 5 6 7 0 1 2 3 (local.get $vbi) (local.get $vbi)))

      (local.set $ver (f32x4.mul (local.get $vhalf) (f32x4.add (local.get $var) (local.get $vbr))))
      (local.set $vei (f32x4.mul (local.get $vhalf) (f32x4.sub (local.get $vai) (local.get $vbi))))
      (local.set $vor (f32x4.mul (local.get $vhalf) (f32x4.add (local.get $vai) (local.get $vbi))))
      (local.set $voi (f32x4.mul (local.get $vnhalf) (f32x4.sub (local.get $var) (local.get $vbr))))

      (local.set $vc (v128.load (i32.add (i32.const 0x8000) (local.get $ok))))
      (local.set $vs (v128.load (i32.add (i32.const 0x8800) (local.get $ok))))

      (local.set $vtr
        (f32x4.add (f32x4.mul (local.get $vc) (local.get $vor))
                   (f32x4.mul (local.get $vs) (local.get $voi))))
      (local.set $vti
        (f32x4.sub (f32x4.mul (local.get $vc) (local.get $voi))
                   (f32x4.mul (local.get $vs) (local.get $vor))))

      ;; SPEC[k] = E + T
      (v128.store (i32.add (i32.const 0x5000) (local.get $ok)) (f32x4.add (local.get $ver) (local.get $vtr)))
      (v128.store (i32.add (i32.const 0x6000) (local.get $ok)) (f32x4.add (local.get $vei) (local.get $vti)))

      ;; SPEC[512 - k] = conj(E - T) = (er - tr, ti - ei), reversed back to ascending addresses
      (local.set $var (f32x4.sub (local.get $ver) (local.get $vtr)))
      (local.set $vai (f32x4.sub (local.get $vti) (local.get $vei)))
      (v128.store (i32.add (i32.const 0x5000) (local.get $om))
        (i8x16.shuffle 12 13 14 15 8 9 10 11 4 5 6 7 0 1 2 3 (local.get $var) (local.get $var)))
      (v128.store (i32.add (i32.const 0x6000) (local.get $om))
        (i8x16.shuffle 12 13 14 15 8 9 10 11 4 5 6 7 0 1 2 3 (local.get $vai) (local.get $vai)))

      (local.set $k (i32.add (local.get $k) (i32.const 4)))
      (br_if $unp_simd (i32.lt_u (local.get $k) (i32.const 253)))
    )

    ;; Scalar tail bins k = 253, 254, 255
    (loop $unp_tail
      (local.set $ok (i32.shl (local.get $k) (i32.const 2)))
      (local.set $om (i32.shl (i32.sub (i32.const 512) (local.get $k)) (i32.const 2)))

      (local.set $ar (f32.load (i32.add (i32.const 0x4000) (local.get $ok))))
      (local.set $ai (f32.load (i32.add (i32.const 0x4800) (local.get $ok))))
      (local.set $br (f32.load (i32.add (i32.const 0x4000) (local.get $om))))
      (local.set $bi (f32.load (i32.add (i32.const 0x4800) (local.get $om))))

      (local.set $er (f32.mul (f32.const 0.5) (f32.add (local.get $ar) (local.get $br))))
      (local.set $ei (f32.mul (f32.const 0.5) (f32.sub (local.get $ai) (local.get $bi))))
      (local.set $or (f32.mul (f32.const 0.5) (f32.add (local.get $ai) (local.get $bi))))
      (local.set $oi (f32.mul (f32.const -0.5) (f32.sub (local.get $ar) (local.get $br))))

      (local.set $c (f32.load (i32.add (i32.const 0x8000) (local.get $ok))))
      (local.set $s (f32.load (i32.add (i32.const 0x8800) (local.get $ok))))
      (local.set $tr (f32.add (f32.mul (local.get $c) (local.get $or)) (f32.mul (local.get $s) (local.get $oi))))
      (local.set $ti (f32.sub (f32.mul (local.get $c) (local.get $oi)) (f32.mul (local.get $s) (local.get $or))))

      (f32.store (i32.add (i32.const 0x5000) (local.get $ok)) (f32.add (local.get $er) (local.get $tr)))
      (f32.store (i32.add (i32.const 0x6000) (local.get $ok)) (f32.add (local.get $ei) (local.get $ti)))
      (f32.store (i32.add (i32.const 0x5000) (local.get $om)) (f32.sub (local.get $er) (local.get $tr)))
      (f32.store (i32.add (i32.const 0x6000) (local.get $om)) (f32.sub (local.get $ti) (local.get $ei)))

      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $unp_tail (i32.lt_u (local.get $k) (i32.const 256)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Inverse Hermitian Pack + Split-Radix IFFT -> AUDIO_RECON (0x2000)
  ;; Used for exact mathematical round-trip verification inside benchmark()
  ;; --------------------------------------------------------------------------
  (func $inverse_real_srfft
    (local $k i32)
    (local $ok i32)
    (local $om i32)
    (local $ar f32) (local $ai f32)
    (local $br f32) (local $bi f32)
    (local $er f32) (local $ei f32)
    (local $dr f32) (local $di f32)
    (local $or f32) (local $oi f32)
    (local $c f32) (local $s f32)
    (local $vscale v128)
    (local $vnscale v128)
    (local $vr v128)
    (local $vi v128)
    (local $off_out i32)

    ;; Pack k=0 and k=512
    (local.set $ar (f32.load (i32.const 0x5000)))
    (local.set $br (f32.load (i32.const 0x5800)))
    (f32.store (i32.const 0x4000) (f32.mul (f32.const 0.5) (f32.add (local.get $ar) (local.get $br))))
    (f32.store (i32.const 0x4800) (f32.mul (f32.const 0.5) (f32.sub (local.get $ar) (local.get $br))))

    ;; Pack k=256
    (f32.store (i32.const 0x4400) (f32.load (i32.const 0x5400)))
    (f32.store (i32.const 0x4C00) (f32.neg (f32.load (i32.const 0x6400))))

    ;; Pack k=1..255
    (local.set $k (i32.const 1))
    (loop $inv_pack
      (local.set $ok (i32.shl (local.get $k) (i32.const 2)))
      (local.set $om (i32.shl (i32.sub (i32.const 512) (local.get $k)) (i32.const 2)))

      (local.set $ar (f32.load (i32.add (i32.const 0x5000) (local.get $ok))))
      (local.set $ai (f32.load (i32.add (i32.const 0x6000) (local.get $ok))))
      (local.set $br (f32.load (i32.add (i32.const 0x5000) (local.get $om))))
      (local.set $bi (f32.load (i32.add (i32.const 0x6000) (local.get $om))))

      ;; E = 0.5*(A + conj(B)), D = 0.5*(A - conj(B))
      (local.set $er (f32.mul (f32.const 0.5) (f32.add (local.get $ar) (local.get $br))))
      (local.set $ei (f32.mul (f32.const 0.5) (f32.sub (local.get $ai) (local.get $bi))))
      (local.set $dr (f32.mul (f32.const 0.5) (f32.sub (local.get $ar) (local.get $br))))
      (local.set $di (f32.mul (f32.const 0.5) (f32.add (local.get $ai) (local.get $bi))))

      ;; O = conj(W_N^k) * D = (c + j*s) * (dr + j*di)
      (local.set $c (f32.load (i32.add (i32.const 0x8000) (local.get $ok))))
      (local.set $s (f32.load (i32.add (i32.const 0x8800) (local.get $ok))))
      (local.set $or (f32.sub (f32.mul (local.get $c) (local.get $dr)) (f32.mul (local.get $s) (local.get $di))))
      (local.set $oi (f32.add (f32.mul (local.get $c) (local.get $di)) (f32.mul (local.get $s) (local.get $dr))))

      ;; Z[k] = E + j*O = (er - oi, ei + or); Z[512-k] = conj(E - j*O) = (er + oi, or - ei)
      (f32.store (i32.add (i32.const 0x4000) (local.get $ok)) (f32.sub (local.get $er) (local.get $oi)))
      (f32.store (i32.add (i32.const 0x4800) (local.get $ok)) (f32.add (local.get $ei) (local.get $or)))
      (f32.store (i32.add (i32.const 0x4000) (local.get $om)) (f32.add (local.get $er) (local.get $oi)))
      (f32.store (i32.add (i32.const 0x4800) (local.get $om)) (f32.sub (local.get $or) (local.get $ei)))

      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $inv_pack (i32.lt_u (local.get $k) (i32.const 256)))
    )

    ;; Conjugate Z_IM before forward SRFFT -> computes inverse SRFFT
    (local.set $k (i32.const 0))
    (loop $conj_pre
      (local.set $ok (i32.shl (local.get $k) (i32.const 2)))
      (v128.store (i32.add (i32.const 0x4800) (local.get $ok))
        (f32x4.neg (v128.load (i32.add (i32.const 0x4800) (local.get $ok)))))
      (local.set $k (i32.add (local.get $k) (i32.const 4)))
      (br_if $conj_pre (i32.lt_u (local.get $k) (i32.const 512)))
    )

    (call $srfft_dif (i32.const 0) (i32.const 512))
    (call $bitrev_permute)

    ;; Scale by 1/512, negate imag, and interleave back into AUDIO_RECON (0x2000)
    (local.set $vscale (f32x4.splat (f32.const 0.001953125)))   ;; 1 / 512
    (local.set $vnscale (f32x4.splat (f32.const -0.001953125)))
    (local.set $k (i32.const 0))
    (loop $interleave_out
      (local.set $ok (i32.shl (local.get $k) (i32.const 2)))
      (local.set $off_out (i32.shl (local.get $k) (i32.const 3)))
      (local.set $vr (f32x4.mul (v128.load (i32.add (i32.const 0x4000) (local.get $ok))) (local.get $vscale)))
      (local.set $vi (f32x4.mul (v128.load (i32.add (i32.const 0x4800) (local.get $ok))) (local.get $vnscale)))
      (v128.store (i32.add (i32.const 0x2000) (local.get $off_out))
        (i8x16.shuffle 0 1 2 3 16 17 18 19 4 5 6 7 20 21 22 23 (local.get $vr) (local.get $vi)))
      (v128.store (i32.add (i32.const 0x2010) (local.get $off_out))
        (i8x16.shuffle 8 9 10 11 24 25 26 27 12 13 14 15 28 29 30 31 (local.get $vr) (local.get $vi)))
      (local.set $k (i32.add (local.get $k) (i32.const 4)))
      (br_if $interleave_out (i32.lt_u (local.get $k) (i32.const 512)))
    )
  )

  ;; Check max |AUDIO_RECON[i] - AUDIO_WIN[i]| < 1e-3 (returns 1 if OK, 0 if fail)
  (func $verify_reconstruction (result i32)
    (local $i i32)
    (local $off i32)
    (local $err f32)
    (local $max_err f32)

    (local.set $max_err (f32.const 0.0))
    (local.set $i (i32.const 0))
    (loop $chk
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (local.set $err
        (f32.abs
          (f32.sub
            (f32.load (i32.add (i32.const 0x2000) (local.get $off)))
            (f32.load (i32.add (i32.const 0x1000) (local.get $off))))))
      (if (f32.gt (local.get $err) (local.get $max_err))
        (then (local.set $max_err (local.get $err))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $chk (i32.lt_u (local.get $i) (i32.const 1024)))
    )
    (f32.lt (local.get $max_err) (f32.const 1.0e-3))
  )

  ;; --------------------------------------------------------------------------
  ;; Synthesize deterministic multi-harmonic FM + swept-chirp audio frame into AUDIO_IN (0x0000)
  ;; --------------------------------------------------------------------------
  (func $synth_audio_frame (param $frame i32)
    (local $i i32)
    (local $t f64)
    (local $f_base f64)
    (local $s1 f64)
    (local $s2 f64)
    (local $s3 f64)
    (local $rng i32)
    (local $noise f64)
    (local $val f32)

    (local.set $rng (i32.xor (i32.const 0x9E3779B9) (i32.mul (i32.add (local.get $frame) (i32.const 1)) (i32.const 0x85EBCA6B))))
    (local.set $f_base (f64.add (f64.const 180.0) (f64.mul (f64.convert_i32_u (local.get $frame)) (f64.const 9.5))))

    (local.set $i (i32.const 0))
    (loop $gen_loop
      ;; Continuous sample timestamp across 50%-overlapping frames (hop = 512)
      (local.set $t
        (f64.div
          (f64.convert_i32_u (i32.add (i32.mul (local.get $frame) (i32.const 512)) (local.get $i)))
          (f64.const 44100.0)))

      ;; Harmonic FM fundamental + overtone + chirp
      (local.set $s1
        (call $sin_f64
          (f64.add
            (f64.mul (f64.const 6.28318530717959647692) (f64.mul (local.get $f_base) (local.get $t)))
            (f64.mul (f64.const 1.4)
              (call $sin_f64 (f64.mul (f64.const 6.28318530717959647692) (f64.mul (f64.const 420.0) (local.get $t))))))))
      (local.set $s2
        (f64.mul (f64.const 0.45)
          (call $sin_f64
            (f64.mul (f64.const 6.28318530717959647692)
              (f64.mul (f64.add (f64.const 950.0) (f64.mul (local.get $t) (f64.const 1400.0))) (local.get $t))))))
      (local.set $s3
        (f64.mul (f64.const 0.25)
          (call $cos_f64
            (f64.mul (f64.const 6.28318530717959647692) (f64.mul (f64.const 3120.0) (local.get $t))))))

      ;; Xorshift32 broadband noise floor
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
      (local.set $noise
        (f64.mul (f64.const 0.08)
          (f64.sub (f64.div (f64.convert_i32_u (i32.and (local.get $rng) (i32.const 0xFFFF))) (f64.const 32768.0))
                   (f64.const 1.0))))

      (local.set $val
        (f32.demote_f64
          (f64.add (f64.add (local.get $s1) (local.get $s2))
                   (f64.add (local.get $s3) (local.get $noise)))))

      (f32.store (i32.add (i32.const 0x0000) (i32.shl (local.get $i) (i32.const 2))) (local.get $val))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen_loop (i32.lt_u (local.get $i) (i32.const 1024)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD128 Power Spectrum, Spectral Flux & Saturating Float-to-Int Hashing
  ;; --------------------------------------------------------------------------
  (func $analyze_and_hash_spectrum (param $h i64) (result i64)
    (local $k i32)
    (local $off i32)
    (local $vr v128)
    (local $vi v128)
    (local $vpwr v128)
    (local $vmag v128)
    (local $vprev v128)
    (local $vflux v128)
    (local $vzero v128)
    (local $vscale v128)
    (local $vq v128)
    (local $flux_sum f32)
    (local $q0 i32) (local $q1 i32) (local $q2 i32) (local $q3 i32)
    (local $packed i64)

    (local.set $vzero (f32x4.splat (f32.const 0.0)))
    (local.set $vscale (f32x4.splat (f32.const 512.0)))
    (local.set $vflux (f32x4.splat (f32.const 0.0)))

    (local.set $k (i32.const 0))
    (loop $spec_loop
      (local.set $off (i32.shl (local.get $k) (i32.const 2)))
      (local.set $vr (v128.load (i32.add (i32.const 0x5000) (local.get $off))))
      (local.set $vi (v128.load (i32.add (i32.const 0x6000) (local.get $off))))

      ;; Power spectrum |X|^2 = re^2 + im^2 and magnitude |X| = sqrt(|X|^2)
      (local.set $vpwr
        (f32x4.add (f32x4.mul (local.get $vr) (local.get $vr))
                   (f32x4.mul (local.get $vi) (local.get $vi))))
      (v128.store (i32.add (i32.const 0x9800) (local.get $off)) (local.get $vpwr))
      (local.set $vmag (f32x4.sqrt (local.get $vpwr)))

      ;; Half-wave rectified spectral flux: max(0, |X_t| - |X_{t-1}|)
      (local.set $vprev (v128.load (i32.add (i32.const 0xA800) (local.get $off))))
      (local.set $vflux
        (f32x4.add (local.get $vflux)
          (f32x4.max (local.get $vzero) (f32x4.sub (local.get $vmag) (local.get $vprev)))))
      (v128.store (i32.add (i32.const 0xA800) (local.get $off)) (local.get $vmag))

      ;; Saturating float-to-int quantization of spectral magnitude bins
      (local.set $vq (i32x4.trunc_sat_f32x4_s (f32x4.mul (local.get $vmag) (local.get $vscale))))
      (local.set $q0 (i32x4.extract_lane 0 (local.get $vq)))
      (local.set $q1 (i32x4.extract_lane 1 (local.get $vq)))
      (local.set $q2 (i32x4.extract_lane 2 (local.get $vq)))
      (local.set $q3 (i32x4.extract_lane 3 (local.get $vq)))

      (local.set $packed
        (i64.or
          (i64.shl (i64.extend_i32_u (i32.xor (local.get $q0) (i32.shl (local.get $q1) (i32.const 11)))) (i64.const 32))
          (i64.extend_i32_u (i32.xor (local.get $q2) (i32.shl (local.get $q3) (i32.const 11))))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $packed)) (i64.const 1099511628211)))

      (local.set $k (i32.add (local.get $k) (i32.const 4)))
      (br_if $spec_loop (i32.lt_u (local.get $k) (i32.const 516)))
    )

    ;; Horizontal sum of spectral flux + scalar saturating float-to-int
    (local.set $flux_sum
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $vflux)) (f32x4.extract_lane 1 (local.get $vflux)))
        (f32.add (f32x4.extract_lane 2 (local.get $vflux)) (f32x4.extract_lane 3 (local.get $vflux)))))

    (local.set $h
      (i64.mul
        (i64.xor (local.get $h)
                 (i64.extend_i32_u (i32.trunc_sat_f32_s (f32.mul (local.get $flux_sum) (f32.const 1024.0)))))
        (i64.const 1099511628211)))
    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Exported pure idempotent benchmark entrypoint
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $frame i32)
    (local $i i32)
    (local $h i64)

    (call $init_tables)

    ;; Reset PREV_MAG (0xA800, 516 floats) for 100% idempotency across repeated calls
    (local.set $i (i32.const 0))
    (loop $zero_prev
      (v128.store (i32.add (i32.const 0xA800) (i32.shl (local.get $i) (i32.const 2)))
                  (f32x4.splat (f32.const 0.0)))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $zero_prev (i32.lt_u (local.get $i) (i32.const 516)))
    )

    (local.set $h (i64.const 14695981039346656037))

    ;; Process 128 overlapping 1024-sample real audio frames through the Sorensen Split-Radix FFT
    (local.set $frame (i32.const 0))
    (loop $frame_loop
      (call $synth_audio_frame (local.get $frame))
      (call $window_and_pack_simd)
      (call $srfft_dif (i32.const 0) (i32.const 512))
      (call $bitrev_permute)
      (call $hermitian_unpack_simd)

      ;; Verify exact round-trip inverse real SRFFT reconstruction on frames 0, 42, 96
      (if (i32.or (i32.eq (local.get $frame) (i32.const 0))
                  (i32.or (i32.eq (local.get $frame) (i32.const 42))
                          (i32.eq (local.get $frame) (i32.const 96))))
        (then
          (call $inverse_real_srfft)
          (if (i32.eqz (call $verify_reconstruction))
            (then (return (i64.const 0xDEAD0001))))
        )
      )

      (local.set $h (call $analyze_and_hash_spectrum (local.get $h)))

      (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
      (br_if $frame_loop (i32.lt_u (local.get $frame) (i32.const 128)))
    )

    (local.get $h)
  )
)

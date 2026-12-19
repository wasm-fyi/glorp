(module
  ;; ============================================================================
  ;; signext-satf2i-edge-probe (Wasm 2.0)
  ;; Exhaustive boundary verification suite for:
  ;;   - All 5 sign-extension instructions:
  ;;       i32.extend8_s, i32.extend16_s,
  ;;       i64.extend8_s, i64.extend16_s, i64.extend32_s
  ;;   - All 8 saturating float-to-int instructions:
  ;;       i32.trunc_sat_f32_s, i32.trunc_sat_f32_u,
  ;;       i32.trunc_sat_f64_s, i32.trunc_sat_f64_u,
  ;;       i64.trunc_sat_f32_s, i64.trunc_sat_f32_u,
  ;;       i64.trunc_sat_f64_s, i64.trunc_sat_f64_u
  ;; Probes qNaN, -qNaN, sNaN, payload NaNs, +-Inf, +-0.0, subnormals,
  ;; negative fractions (-0.9999999, -0.5, -1.0), exact INT/UINT 32/64
  ;; boundary ULPs, dynamic runtime NaN/Inf generation, and negative-byte/
  ;; upper-garbage sign-extension bit vectors.
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  ;; 1 page linear memory:
  ;;   0x0000..0x0100 : 32 x i32 sign-extension boundary vector
  ;;   0x0100..0x0200 : 24 x i64 sign-extension boundary vector
  ;;   0x0200..0x0400 : 48 x f32 (bit-exact i32) boundary vector
  ;;   0x0400..0x0800 : 52 x f64 (bit-exact i64) boundary vector
  (memory $mem 1)

  ;; ----------------------------------------------------------------------------
  ;; Helper: 64-bit SplitMix/FNV mixer
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local.set $h (i64.xor (local.get $h) (local.get $v)))
    (local.set $h (i64.mul (local.get $h) (i64.const 0x100000001b3)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Populate deterministic test vectors in linear memory
  ;; ----------------------------------------------------------------------------
  (func $init_vectors
    ;; --- Vector 1: 32 x i32 sign-ext test inputs at 0x0000 ---
    (i32.store (i32.const 0)   (i32.const 0x00000000))
    (i32.store (i32.const 4)   (i32.const 0x00000001))
    (i32.store (i32.const 8)   (i32.const 0x0000007f))
    (i32.store (i32.const 12)  (i32.const 0x00000080))
    (i32.store (i32.const 16)  (i32.const 0x00000081))
    (i32.store (i32.const 20)  (i32.const 0x000000fe))
    (i32.store (i32.const 24)  (i32.const 0x000000ff))
    (i32.store (i32.const 28)  (i32.const 0x00000100))
    (i32.store (i32.const 32)  (i32.const 0x00007f7f))
    (i32.store (i32.const 36)  (i32.const 0x00007f80))
    (i32.store (i32.const 40)  (i32.const 0x00007fff))
    (i32.store (i32.const 44)  (i32.const 0x00008000))
    (i32.store (i32.const 48)  (i32.const 0x0000807f))
    (i32.store (i32.const 52)  (i32.const 0x00008080))
    (i32.store (i32.const 56)  (i32.const 0x0000ff7f))
    (i32.store (i32.const 60)  (i32.const 0x0000ffff))
    (i32.store (i32.const 64)  (i32.const 0x7fff007f))
    (i32.store (i32.const 68)  (i32.const 0x7fff0080))
    (i32.store (i32.const 72)  (i32.const 0x7fff7fff))
    (i32.store (i32.const 76)  (i32.const 0x7fff8000))
    (i32.store (i32.const 80)  (i32.const 0x80000000))
    (i32.store (i32.const 84)  (i32.const 0x8000007f))
    (i32.store (i32.const 88)  (i32.const 0x80000080))
    (i32.store (i32.const 92)  (i32.const 0x80007fff))
    (i32.store (i32.const 96)  (i32.const 0x80008000))
    (i32.store (i32.const 100) (i32.const 0xdeadbe80))
    (i32.store (i32.const 104) (i32.const 0xdeadbe7f))
    (i32.store (i32.const 108) (i32.const 0xcafe807f))
    (i32.store (i32.const 112) (i32.const 0xcafe7f80))
    (i32.store (i32.const 116) (i32.const 0xffff0000))
    (i32.store (i32.const 120) (i32.const 0xffffff7f))
    (i32.store (i32.const 124) (i32.const 0xffffffff))

    ;; --- Vector 2: 24 x i64 sign-ext test inputs at 0x0100 (256) ---
    (i64.store (i32.const 256) (i64.const 0x0000000000000000))
    (i64.store (i32.const 264) (i64.const 0x000000000000007f))
    (i64.store (i32.const 272) (i64.const 0x0000000000000080))
    (i64.store (i32.const 280) (i64.const 0x00000000000000ff))
    (i64.store (i32.const 288) (i64.const 0x0000000000007fff))
    (i64.store (i32.const 296) (i64.const 0x0000000000008000))
    (i64.store (i32.const 304) (i64.const 0x000000000000ffff))
    (i64.store (i32.const 312) (i64.const 0x000000007fffffff))
    (i64.store (i32.const 320) (i64.const 0x0000000080000000))
    (i64.store (i32.const 328) (i64.const 0x0000000080008080))
    (i64.store (i32.const 336) (i64.const 0x00000000ffffffff))
    (i64.store (i32.const 344) (i64.const 0x0000000100000000))
    (i64.store (i32.const 352) (i64.const 0x7fffffff0000007f))
    (i64.store (i32.const 360) (i64.const 0x7fffffff00000080))
    (i64.store (i32.const 368) (i64.const 0x7fffffff00007fff))
    (i64.store (i32.const 376) (i64.const 0x7fffffff00008000))
    (i64.store (i32.const 384) (i64.const 0x7fffffff7fffffff))
    (i64.store (i32.const 392) (i64.const 0x7fffffff80000000))
    (i64.store (i32.const 400) (i64.const 0x8000000000000000))
    (i64.store (i32.const 408) (i64.const 0xdeadbeef80007f80))
    (i64.store (i32.const 416) (i64.const 0xcafebabe7fff807f))
    (i64.store (i32.const 424) (i64.const 0xffffffff7fffffff))
    (i64.store (i32.const 432) (i64.const 0xffffffff80000000))
    (i64.store (i32.const 440) (i64.const 0xffffffffffffffff))

    ;; --- Vector 3: 48 x f32 exact IEEE-754 bit patterns at 0x0200 (512) ---
    (i32.store (i32.const 512) (i32.const 0x00000000)) ;; +0.0
    (i32.store (i32.const 516) (i32.const 0x80000000)) ;; -0.0
    (i32.store (i32.const 520) (i32.const 0x00000001)) ;; +min_subnormal
    (i32.store (i32.const 524) (i32.const 0x80000001)) ;; -min_subnormal
    (i32.store (i32.const 528) (i32.const 0x007fffff)) ;; +max_subnormal
    (i32.store (i32.const 532) (i32.const 0x807fffff)) ;; -max_subnormal
    (i32.store (i32.const 536) (i32.const 0x3f000000)) ;; +0.5
    (i32.store (i32.const 540) (i32.const 0xbf000000)) ;; -0.5
    (i32.store (i32.const 544) (i32.const 0x3f7fffff)) ;; +0.99999994
    (i32.store (i32.const 548) (i32.const 0xbf7fffff)) ;; -0.99999994 (trunc -> 0 for both s/u)
    (i32.store (i32.const 552) (i32.const 0x3f800000)) ;; +1.0
    (i32.store (i32.const 556) (i32.const 0xbf800000)) ;; -1.0 (u saturates to 0)
    (i32.store (i32.const 560) (i32.const 0xbfc00000)) ;; -1.5
    (i32.store (i32.const 564) (i32.const 0x422b0000)) ;; +42.75
    (i32.store (i32.const 568) (i32.const 0xc22b0000)) ;; -42.75
    (i32.store (i32.const 572) (i32.const 0x47000000)) ;; +32768.0
    (i32.store (i32.const 576) (i32.const 0xc7000000)) ;; -32768.0
    (i32.store (i32.const 580) (i32.const 0x4effffff)) ;; +2^31 - 128 (max f32 < 2^31)
    (i32.store (i32.const 584) (i32.const 0x4f000000)) ;; +2^31 (i32_s saturates to INT32_MAX)
    (i32.store (i32.const 588) (i32.const 0x4f000001)) ;; +2^31 + 256
    (i32.store (i32.const 592) (i32.const 0xceffffff)) ;; -2^31 + 128
    (i32.store (i32.const 596) (i32.const 0xcf000000)) ;; -2^31 (exact INT32_MIN)
    (i32.store (i32.const 600) (i32.const 0xcf000001)) ;; -2^31 - 256 (saturates to INT32_MIN)
    (i32.store (i32.const 604) (i32.const 0x4f7fffff)) ;; +2^32 - 256 (max f32 < 2^32)
    (i32.store (i32.const 608) (i32.const 0x4f800000)) ;; +2^32 (i32_u saturates to UINT32_MAX)
    (i32.store (i32.const 612) (i32.const 0x4f800001)) ;; +2^32 + 512
    (i32.store (i32.const 616) (i32.const 0xcf800000)) ;; -2^32
    (i32.store (i32.const 620) (i32.const 0x5effffff)) ;; +2^63 - 1 ULP
    (i32.store (i32.const 624) (i32.const 0x5f000000)) ;; +2^63 (i64_s saturates to INT64_MAX)
    (i32.store (i32.const 628) (i32.const 0x5f000001)) ;; +2^63 + 1 ULP
    (i32.store (i32.const 632) (i32.const 0xdeffffff)) ;; -2^63 + 1 ULP
    (i32.store (i32.const 636) (i32.const 0xdf000000)) ;; -2^63 (exact INT64_MIN)
    (i32.store (i32.const 640) (i32.const 0xdf000001)) ;; -2^63 - 1 ULP (saturates to INT64_MIN)
    (i32.store (i32.const 644) (i32.const 0x5f7fffff)) ;; +2^64 - 1 ULP
    (i32.store (i32.const 648) (i32.const 0x5f800000)) ;; +2^64 (i64_u saturates to UINT64_MAX)
    (i32.store (i32.const 652) (i32.const 0x5f800001)) ;; +2^64 + 1 ULP
    (i32.store (i32.const 656) (i32.const 0xdf800000)) ;; -2^64
    (i32.store (i32.const 660) (i32.const 0x60ad78ec)) ;; +1e20
    (i32.store (i32.const 664) (i32.const 0xe0ad78ec)) ;; -1e20
    (i32.store (i32.const 668) (i32.const 0x7f7fffff)) ;; +FLT_MAX
    (i32.store (i32.const 672) (i32.const 0xff7fffff)) ;; -FLT_MAX
    (i32.store (i32.const 676) (i32.const 0x7f800000)) ;; +Inf
    (i32.store (i32.const 680) (i32.const 0xff800000)) ;; -Inf
    (i32.store (i32.const 684) (i32.const 0x7fc00000)) ;; +qNaN
    (i32.store (i32.const 688) (i32.const 0xffc00000)) ;; -qNaN
    (i32.store (i32.const 692) (i32.const 0x7f800001)) ;; +sNaN
    (i32.store (i32.const 696) (i32.const 0xff800001)) ;; -sNaN
    (i32.store (i32.const 700) (i32.const 0x7fd5a5a5)) ;; payload NaN

    ;; --- Vector 4: 52 x f64 exact IEEE-754 bit patterns at 0x0400 (1024) ---
    (i64.store (i32.const 1024) (i64.const 0x0000000000000000)) ;; +0.0
    (i64.store (i32.const 1032) (i64.const 0x8000000000000000)) ;; -0.0
    (i64.store (i32.const 1040) (i64.const 0x0000000000000001)) ;; +min_subnormal
    (i64.store (i32.const 1048) (i64.const 0x8000000000000001)) ;; -min_subnormal
    (i64.store (i32.const 1056) (i64.const 0x000fffffffffffff)) ;; +max_subnormal
    (i64.store (i32.const 1064) (i64.const 0x800fffffffffffff)) ;; -max_subnormal
    (i64.store (i32.const 1072) (i64.const 0x3fe0000000000000)) ;; +0.5
    (i64.store (i32.const 1080) (i64.const 0xbfe0000000000000)) ;; -0.5
    (i64.store (i32.const 1088) (i64.const 0x3fefffffffffffff)) ;; +1 - 1 ULP
    (i64.store (i32.const 1096) (i64.const 0xbfefffffffffffff)) ;; -1 + 1 ULP (trunc -> 0 for s/u)
    (i64.store (i32.const 1104) (i64.const 0x3ff0000000000000)) ;; +1.0
    (i64.store (i32.const 1112) (i64.const 0xbff0000000000000)) ;; -1.0
    (i64.store (i32.const 1120) (i64.const 0xbff0000000000001)) ;; -1.0 - 1 ULP
    (i64.store (i32.const 1128) (i64.const 0x40fe240e00000000)) ;; +123456.875
    (i64.store (i32.const 1136) (i64.const 0xc0fe240e00000000)) ;; -123456.875
    (i64.store (i32.const 1144) (i64.const 0x41dfffffffc00000)) ;; +2147483647.0 (INT32_MAX)
    (i64.store (i32.const 1152) (i64.const 0x41dfffffffffffff)) ;; +2147483647.9999998 (trunc -> INT32_MAX)
    (i64.store (i32.const 1160) (i64.const 0x41e0000000000000)) ;; +2147483648.0 (i32_s saturates!)
    (i64.store (i32.const 1168) (i64.const 0xc1dfffffffffffff)) ;; -2147483647.9999998
    (i64.store (i32.const 1176) (i64.const 0xc1e0000000000000)) ;; -2147483648.0 (exact INT32_MIN)
    (i64.store (i32.const 1184) (i64.const 0xc1e0000000100000)) ;; -2147483648.5 (trunc -> INT32_MIN)
    (i64.store (i32.const 1192) (i64.const 0xc1e00000001fffff)) ;; -2147483648.9999998 (trunc -> INT32_MIN)
    (i64.store (i32.const 1200) (i64.const 0xc1e0000000200000)) ;; -2147483649.0 (saturates to INT32_MIN)
    (i64.store (i32.const 1208) (i64.const 0x41efffffffe00000)) ;; +4294967295.0 (UINT32_MAX)
    (i64.store (i32.const 1216) (i64.const 0x41efffffffffffff)) ;; +4294967295.9999995 (trunc -> UINT32_MAX)
    (i64.store (i32.const 1224) (i64.const 0x41f0000000000000)) ;; +4294967296.0 (i32_u saturates!)
    (i64.store (i32.const 1232) (i64.const 0xc1f0000000000000)) ;; -4294967296.0
    (i64.store (i32.const 1240) (i64.const 0x433fffffffffffff)) ;; +2^53 - 1
    (i64.store (i32.const 1248) (i64.const 0x4340000000000000)) ;; +2^53
    (i64.store (i32.const 1256) (i64.const 0xc340000000000000)) ;; -2^53
    (i64.store (i32.const 1264) (i64.const 0x43dffffffffffffe)) ;; +2^63 - 2048
    (i64.store (i32.const 1272) (i64.const 0x43dfffffffffffff)) ;; +2^63 - 1024 (max f64 < 2^63)
    (i64.store (i32.const 1280) (i64.const 0x43e0000000000000)) ;; +2^63 (i64_s saturates to INT64_MAX)
    (i64.store (i32.const 1288) (i64.const 0x43e0000000000001)) ;; +2^63 + 2048
    (i64.store (i32.const 1296) (i64.const 0xc3dfffffffffffff)) ;; -2^63 + 1024
    (i64.store (i32.const 1304) (i64.const 0xc3e0000000000000)) ;; -2^63 (exact INT64_MIN)
    (i64.store (i32.const 1312) (i64.const 0xc3e0000000000001)) ;; -2^63 - 2048 (saturates to INT64_MIN)
    (i64.store (i32.const 1320) (i64.const 0x43effffffffffffe)) ;; +2^64 - 4096
    (i64.store (i32.const 1328) (i64.const 0x43efffffffffffff)) ;; +2^64 - 2048 (max f64 < 2^64)
    (i64.store (i32.const 1336) (i64.const 0x43f0000000000000)) ;; +2^64 (i64_u saturates to UINT64_MAX)
    (i64.store (i32.const 1344) (i64.const 0x43f0000000000001)) ;; +2^64 + 4096
    (i64.store (i32.const 1352) (i64.const 0xc3f0000000000000)) ;; -2^64
    (i64.store (i32.const 1360) (i64.const 0x7fefffffffffffff)) ;; +DBL_MAX
    (i64.store (i32.const 1368) (i64.const 0xffefffffffffffff)) ;; -DBL_MAX
    (i64.store (i32.const 1376) (i64.const 0x7ff0000000000000)) ;; +Inf
    (i64.store (i32.const 1384) (i64.const 0xfff0000000000000)) ;; -Inf
    (i64.store (i32.const 1392) (i64.const 0x7ff8000000000000)) ;; +qNaN
    (i64.store (i32.const 1400) (i64.const 0xfff8000000000000)) ;; -qNaN
    (i64.store (i32.const 1408) (i64.const 0x7ff0000000000001)) ;; +sNaN
    (i64.store (i32.const 1416) (i64.const 0xfff0000000000001)) ;; -sNaN
    (i64.store (i32.const 1424) (i64.const 0x7ffcafebabe12345)) ;; payload NaN 1
    (i64.store (i32.const 1432) (i64.const 0xffffffffffffffff)) ;; payload NaN 2
  )

  ;; ----------------------------------------------------------------------------
  ;; Part A: Verify all 5 sign-extension instructions (extend8_s / 16_s / 32_s)
  ;;         across boundary vectors + full 256-byte & strided high-noise sweeps.
  ;;         Self-checks every op against shift-left/arithmetic-shift-right!
  ;; ----------------------------------------------------------------------------
  (func $probe_signext (param $h i64) (param $round i32) (result i64)
    (local $i i32)
    (local $x32 i32)
    (local $e8_32 i32)
    (local $e16_32 i32)
    (local $ref32 i32)
    (local $x64 i64)
    (local $e8_64 i64)
    (local $e16_64 i64)
    (local $e32_64 i64)
    (local $ref64 i64)
    (local $noise32 i32)
    (local $noise64 i64)

    ;; 1. Boundary vector of 32 x i32 inputs
    (local.set $i (i32.const 0))
    (loop $v32_lp
      (local.set $x32 (i32.load (i32.shl (local.get $i) (i32.const 2))))
      (local.set $e8_32  (i32.extend8_s  (local.get $x32)))
      (local.set $e16_32 (i32.extend16_s (local.get $x32)))

      ;; Invariant check against shift reference
      (local.set $ref32 (i32.shr_s (i32.shl (local.get $x32) (i32.const 24)) (i32.const 24)))
      (if (i32.ne (local.get $e8_32) (local.get $ref32)) (then (unreachable)))
      (local.set $ref32 (i32.shr_s (i32.shl (local.get $x32) (i32.const 16)) (i32.const 16)))
      (if (i32.ne (local.get $e16_32) (local.get $ref32)) (then (unreachable)))

      (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $e8_32))))
      (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $e16_32))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $v32_lp (i32.lt_u (local.get $i) (i32.const 32)))
    )

    ;; 2. Boundary vector of 24 x i64 inputs
    (local.set $i (i32.const 0))
    (loop $v64_lp
      (local.set $x64 (i64.load (i32.add (i32.const 256) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $e8_64  (i64.extend8_s  (local.get $x64)))
      (local.set $e16_64 (i64.extend16_s (local.get $x64)))
      (local.set $e32_64 (i64.extend32_s (local.get $x64)))

      ;; Invariant checks against shift references
      (local.set $ref64 (i64.shr_s (i64.shl (local.get $x64) (i64.const 56)) (i64.const 56)))
      (if (i64.ne (local.get $e8_64) (local.get $ref64)) (then (unreachable)))
      (local.set $ref64 (i64.shr_s (i64.shl (local.get $x64) (i64.const 48)) (i64.const 48)))
      (if (i64.ne (local.get $e16_64) (local.get $ref64)) (then (unreachable)))
      (local.set $ref64 (i64.shr_s (i64.shl (local.get $x64) (i64.const 32)) (i64.const 32)))
      (if (i64.ne (local.get $e32_64) (local.get $ref64)) (then (unreachable)))

      (local.set $h (call $mix64 (local.get $h) (local.get $e8_64)))
      (local.set $h (call $mix64 (local.get $h) (local.get $e16_64)))
      (local.set $h (call $mix64 (local.get $h) (local.get $e32_64)))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $v64_lp (i32.lt_u (local.get $i) (i32.const 24)))
    )

    ;; 3. Exhaustive 256-byte sweep with rotating upper-bit garbage
    (local.set $noise32 (i32.mul (i32.add (local.get $round) (i32.const 1)) (i32.const 0x9e377900)))
    (local.set $noise64 (i64.mul (i64.extend_i32_u (i32.add (local.get $round) (i32.const 1))) (i64.const 0x9e3779b97f4a7c00)))
    (local.set $i (i32.const 0))
    (loop $byte_lp
      (local.set $x32 (i32.or (i32.and (local.get $noise32) (i32.const 0xffffff00)) (local.get $i)))
      (local.set $x64 (i64.or (i64.and (local.get $noise64) (i64.const 0xffffffffffffff00)) (i64.extend_i32_u (local.get $i))))

      (local.set $e8_32  (i32.extend8_s  (local.get $x32)))
      (local.set $e16_32 (i32.extend16_s (i32.xor (local.get $x32) (i32.shl (local.get $i) (i32.const 8)))))
      (local.set $e8_64  (i64.extend8_s  (local.get $x64)))
      (local.set $e16_64 (i64.extend16_s (i64.xor (local.get $x64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 8)))))
      (local.set $e32_64 (i64.extend32_s (i64.xor (local.get $x64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 24)))))

      (local.set $h (call $mix64 (local.get $h) (i64.xor (i64.extend_i32_u (local.get $e8_32)) (i64.extend_i32_u (local.get $e16_32)))))
      (local.set $h (call $mix64 (local.get $h) (i64.xor (local.get $e8_64) (i64.xor (local.get $e16_64) (local.get $e32_64)))))

      (local.set $noise32 (i32.rotl (local.get $noise32) (i32.const 7)))
      (local.set $noise64 (i64.rotl (local.get $noise64) (i64.const 11)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $byte_lp (i32.lt_u (local.get $i) (i32.const 256)))
    )

    (local.get $h)
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: Apply all 4 f32 trunc_sat ops to a single f32 and fold into $h
  ;; ----------------------------------------------------------------------------
  (func $probe_one_f32 (param $h i64) (param $v f32) (result i64)
    (local $s32 i32)
    (local $u32 i32)
    (local $s64 i64)
    (local $u64 i64)

    (local.set $s32 (i32.trunc_sat_f32_s (local.get $v)))
    (local.set $u32 (i32.trunc_sat_f32_u (local.get $v)))
    (local.set $s64 (i64.trunc_sat_f32_s (local.get $v)))
    (local.set $u64 (i64.trunc_sat_f32_u (local.get $v)))

    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $s32))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $u32))))
    (local.set $h (call $mix64 (local.get $h) (local.get $s64)))
    (call $mix64 (local.get $h) (local.get $u64))
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: Apply all 4 f64 trunc_sat ops to a single f64 and fold into $h
  ;; ----------------------------------------------------------------------------
  (func $probe_one_f64 (param $h i64) (param $v f64) (result i64)
    (local $s32 i32)
    (local $u32 i32)
    (local $s64 i64)
    (local $u64 i64)

    (local.set $s32 (i32.trunc_sat_f64_s (local.get $v)))
    (local.set $u32 (i32.trunc_sat_f64_u (local.get $v)))
    (local.set $s64 (i64.trunc_sat_f64_s (local.get $v)))
    (local.set $u64 (i64.trunc_sat_f64_u (local.get $v)))

    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $s32))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $u32))))
    (local.set $h (call $mix64 (local.get $h) (local.get $s64)))
    (call $mix64 (local.get $h) (local.get $u64))
  )

  ;; ----------------------------------------------------------------------------
  ;; Part B: Probe all 8 saturating trunc_sat_f*_s/u ops over boundary vectors,
  ;;         ULP neighborhoods, and dynamically computed NaN / +-Inf values
  ;; ----------------------------------------------------------------------------
  (func $probe_sat_f2i (param $h i64) (param $round i32) (result i64)
    (local $i i32)
    (local $d i32)
    (local $bits32 i32)
    (local $bits64 i64)
    (local $z32 f32)
    (local $z64 f64)
    (local $inf32 f32)
    (local $inf64 f64)
    (local $neg_f32 f32)
    (local $neg_f64 f64)

    ;; 1. All 48 f32 boundary entries + ULP neighborhood (-2..+2)
    (local.set $i (i32.const 0))
    (loop $f32_lp
      (local.set $bits32 (i32.load (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 2)))))
      (local.set $d (i32.const -2))
      (loop $ulp32_lp
        (local.set $h (call $probe_one_f32 (local.get $h) (f32.reinterpret_i32 (i32.add (local.get $bits32) (local.get $d)))))
        (local.set $d (i32.add (local.get $d) (i32.const 1)))
        (br_if $ulp32_lp (i32.le_s (local.get $d) (i32.const 2)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $f32_lp (i32.lt_u (local.get $i) (i32.const 48)))
    )

    ;; 2. All 52 f64 boundary entries + ULP neighborhood (-2..+2)
    (local.set $i (i32.const 0))
    (loop $f64_lp
      (local.set $bits64 (i64.load (i32.add (i32.const 1024) (i32.shl (local.get $i) (i32.const 3)))))
      (local.set $d (i32.const -2))
      (loop $ulp64_lp
        (local.set $h (call $probe_one_f64 (local.get $h) (f64.reinterpret_i64 (i64.add (local.get $bits64) (i64.extend_i32_s (local.get $d))))))
        (local.set $d (i32.add (local.get $d) (i32.const 1)))
        (br_if $ulp64_lp (i32.le_s (local.get $d) (i32.const 2)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $f64_lp (i32.lt_u (local.get $i) (i32.const 52)))
    )

    ;; 3. Dynamically computed NaN & +-Inf values (prevents static constant folding!)
    (local.set $z32 (f32.convert_i32_s (i32.and (local.get $round) (i32.const 0))))
    (local.set $z64 (f64.convert_i32_s (i32.and (local.get $round) (i32.const 0))))
    (local.set $neg_f32 (f32.neg (f32.convert_i32_s (i32.add (local.get $round) (i32.const 1)))))
    (local.set $neg_f64 (f64.neg (f64.convert_i32_s (i32.add (local.get $round) (i32.const 1)))))

    ;; Dynamic +Inf, -Inf, 0/0 NaN, Inf-Inf NaN, sqrt(-n) NaN (f32)
    (local.set $inf32 (f32.div (f32.const 1.0) (local.get $z32)))
    (local.set $h (call $probe_one_f32 (local.get $h) (local.get $inf32)))
    (local.set $h (call $probe_one_f32 (local.get $h) (f32.neg (local.get $inf32))))
    (local.set $h (call $probe_one_f32 (local.get $h) (f32.div (local.get $z32) (local.get $z32))))
    (local.set $h (call $probe_one_f32 (local.get $h) (f32.sub (local.get $inf32) (local.get $inf32))))
    (local.set $h (call $probe_one_f32 (local.get $h) (f32.sqrt (local.get $neg_f32))))

    ;; Dynamic +Inf, -Inf, 0/0 NaN, Inf-Inf NaN, sqrt(-n) NaN (f64)
    (local.set $inf64 (f64.div (f64.const 1.0) (local.get $z64)))
    (local.set $h (call $probe_one_f64 (local.get $h) (local.get $inf64)))
    (local.set $h (call $probe_one_f64 (local.get $h) (f64.neg (local.get $inf64))))
    (local.set $h (call $probe_one_f64 (local.get $h) (f64.div (local.get $z64) (local.get $z64))))
    (local.set $h (call $probe_one_f64 (local.get $h) (f64.sub (local.get $inf64) (local.get $inf64))))
    (local.set $h (call $probe_one_f64 (local.get $h) (f64.sqrt (local.get $neg_f64))))

    ;; Verify spec guarantee: all 8 trunc_sat ops MUST return 0 on dynamic NaN!
    (if (i32.ne (i32.trunc_sat_f32_s (f32.sqrt (local.get $neg_f32))) (i32.const 0)) (then (unreachable)))
    (if (i32.ne (i32.trunc_sat_f32_u (f32.sqrt (local.get $neg_f32))) (i32.const 0)) (then (unreachable)))
    (if (i64.ne (i64.trunc_sat_f32_s (f32.sqrt (local.get $neg_f32))) (i64.const 0)) (then (unreachable)))
    (if (i64.ne (i64.trunc_sat_f32_u (f32.sqrt (local.get $neg_f32))) (i64.const 0)) (then (unreachable)))
    (if (i32.ne (i32.trunc_sat_f64_s (f64.sqrt (local.get $neg_f64))) (i32.const 0)) (then (unreachable)))
    (if (i32.ne (i32.trunc_sat_f64_u (f64.sqrt (local.get $neg_f64))) (i32.const 0)) (then (unreachable)))
    (if (i64.ne (i64.trunc_sat_f64_s (f64.sqrt (local.get $neg_f64))) (i64.const 0)) (then (unreachable)))
    (if (i64.ne (i64.trunc_sat_f64_u (f64.sqrt (local.get $neg_f64))) (i64.const 0)) (then (unreachable)))

    ;; Cross-check finite in-range trapping trunc ops match trunc_sat identically
    nop
    (if (i32.ne (i32.trunc_f32_s (f32.const -12345.75)) (i32.trunc_sat_f32_s (f32.const -12345.75))) (then (unreachable)))
    (if (i32.ne (i32.trunc_f32_u (f32.const 54321.5)) (i32.trunc_sat_f32_u (f32.const 54321.5))) (then (unreachable)))
    (if (i32.ne (i32.trunc_f64_s (f64.const -987654.25)) (i32.trunc_sat_f64_s (f64.const -987654.25))) (then (unreachable)))
    (if (i32.ne (i32.trunc_f64_u (f64.const 987654.75)) (i32.trunc_sat_f64_u (f64.const 987654.75))) (then (unreachable)))
    (if (i64.ne (i64.trunc_f32_s (f32.const -123456.0)) (i64.trunc_sat_f32_s (f32.const -123456.0))) (then (unreachable)))
    (if (i64.ne (i64.trunc_f32_u (f32.const 654321.0)) (i64.trunc_sat_f32_u (f32.const 654321.0))) (then (unreachable)))
    (if (i64.ne (i64.trunc_f64_s (f64.const -9876543210.5)) (i64.trunc_sat_f64_s (f64.const -9876543210.5))) (then (unreachable)))
    (if (i64.ne (i64.trunc_f64_u (f64.const 9876543210.5)) (i64.trunc_sat_f64_u (f64.const 9876543210.5))) (then (unreachable)))

    (local.get $h)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark: runs 16 rounds of sign-ext + saturating trunc_sat probes
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $hash i64)

    (call $init_vectors)

    (local.set $hash (i64.const 0xcbf29ce484222325))
    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $hash (call $probe_signext (local.get $hash) (local.get $round)))
      (local.set $hash (call $probe_sat_f2i (local.get $hash) (local.get $round)))
      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 16)))
    )

    (local.get $hash)
  )
)

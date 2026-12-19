(module
  ;; ============================================================================
  ;; mvp-conv-reinterpret-suite (Wasm 1.0 MVP)
  ;; Covers ALL 25 Wasm 1.0 MVP scalar conversion & reinterpretation opcodes:
  ;;   Integer wrap/extend (3):
  ;;     i32.wrap_i64, i64.extend_i32_s, i64.extend_i32_u
  ;;   Float-to-int truncations with exact trap-safe boundary guards (8):
  ;;     i32.trunc_f32_s, i32.trunc_f32_u, i32.trunc_f64_s, i32.trunc_f64_u,
  ;;     i64.trunc_f32_s, i64.trunc_f32_u, i64.trunc_f64_s, i64.trunc_f64_u
  ;;   Int-to-float conversions (8):
  ;;     f32.convert_i32_s, f32.convert_i32_u, f32.convert_i64_s, f32.convert_i64_u,
  ;;     f64.convert_i32_s, f64.convert_i32_u, f64.convert_i64_s, f64.convert_i64_u
  ;;   Float width conversions (2):
  ;;     f32.demote_f64, f64.promote_f32
  ;;   Bitwise reinterprets (4):
  ;;     i32.reinterpret_f32, i64.reinterpret_f64,
  ;;     f32.reinterpret_i32, f64.reinterpret_i64
  ;; Strictly pure, zero imports, Wasm 1.0 MVP compliant, idempotent, and
  ;; canonicalizes NaN payloads before hashing for cross-engine bit-exactness.
  ;; ============================================================================

  ;; Linear memory layout (1 page = 64 KiB):
  ;;   0x0000..0x007F : 32 x i32 boundary integer table (128 B)
  ;;   0x0100..0x01FF : 32 x i64 boundary integer table (256 B)
  ;;   0x0200..0x029F : 40 x f32 boundary float table   (160 B)
  ;;   0x0300..0x043F : 40 x f64 boundary float table   (320 B)
  (memory 1)

  ;; ----------------------------------------------------------------------------
  ;; SplitMix64 mixing helper
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $acc i64) (param $val i64) (result i64)
    (local $z i64)
    (local.set $z (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministic NaN-canonicalizing bit extractors (preserves -0.0, +/-inf,
  ;; all subnormals, and every finite bit pattern; maps any NaN to canonical qNaN)
  ;; ----------------------------------------------------------------------------
  (func $bits_f32 (param $x f32) (result i32)
    (if (result i32) (f32.ne (local.get $x) (local.get $x))
      (then (i32.const 0x7fc00000))
      (else (i32.reinterpret_f32 (local.get $x)))
    )
  )

  (func $bits_f64 (param $x f64) (result i64)
    (if (result i64) (f64.ne (local.get $x) (local.get $x))
      (then (i64.const 0x7ff8000000000000))
      (else (i64.reinterpret_f64 (local.get $x)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Populate all 4 boundary matrices deterministically
  ;; ----------------------------------------------------------------------------
  (func $init_tables
    ;; --- 32 x i32 boundaries at 0x0000 (ties-to-even around 2^24, INT_MIN/MAX) ---
    (i32.store (i32.const 0x0000) (i32.const 0))
    (i32.store (i32.const 0x0004) (i32.const 1))
    (i32.store (i32.const 0x0008) (i32.const -1))
    (i32.store (i32.const 0x000c) (i32.const 2))
    (i32.store (i32.const 0x0010) (i32.const -2))
    (i32.store (i32.const 0x0014) (i32.const 127))
    (i32.store (i32.const 0x0018) (i32.const -128))
    (i32.store (i32.const 0x001c) (i32.const 32767))
    (i32.store (i32.const 0x0020) (i32.const -32768))
    (i32.store (i32.const 0x0024) (i32.const 65535))
    (i32.store (i32.const 0x0028) (i32.const 8388607))      ;; 2^23 - 1
    (i32.store (i32.const 0x002c) (i32.const 8388608))      ;; 2^23
    (i32.store (i32.const 0x0030) (i32.const 16777215))     ;; 2^24 - 1
    (i32.store (i32.const 0x0034) (i32.const 16777216))     ;; 2^24
    (i32.store (i32.const 0x0038) (i32.const 16777217))     ;; 2^24 + 1 (ties-to-even -> 2^24)
    (i32.store (i32.const 0x003c) (i32.const 16777218))     ;; 2^24 + 2 (exact)
    (i32.store (i32.const 0x0040) (i32.const 16777219))     ;; 2^24 + 3 (ties-to-even -> 2^24 + 4)
    (i32.store (i32.const 0x0044) (i32.const -16777217))    ;; -(2^24 + 1)
    (i32.store (i32.const 0x0048) (i32.const -16777219))    ;; -(2^24 + 3)
    (i32.store (i32.const 0x004c) (i32.const 33554434))     ;; 2^25 + 2 (halfway -> even)
    (i32.store (i32.const 0x0050) (i32.const 33554438))     ;; 2^25 + 6 (halfway -> even)
    (i32.store (i32.const 0x0054) (i32.const 0x3fffffff))
    (i32.store (i32.const 0x0058) (i32.const 0x40000000))
    (i32.store (i32.const 0x005c) (i32.const 0x7fffff80))   ;; 2^31 - 128 (largest exact f32 < 2^31)
    (i32.store (i32.const 0x0060) (i32.const 0x7fffff81))   ;; rounds up to 2^31 in f32
    (i32.store (i32.const 0x0064) (i32.const 0x7ffffffe))
    (i32.store (i32.const 0x0068) (i32.const 0x7fffffff))   ;; INT32_MAX
    (i32.store (i32.const 0x006c) (i32.const 0x80000000))   ;; INT32_MIN
    (i32.store (i32.const 0x0070) (i32.const 0x80000001))   ;; INT32_MIN + 1
    (i32.store (i32.const 0x0074) (i32.const 0xffffff00))   ;; 2^32 - 256
    (i32.store (i32.const 0x0078) (i32.const 0xfffffffe))
    (i32.store (i32.const 0x007c) (i32.const 0x55555555))

    ;; --- 32 x i64 boundaries at 0x0100 (ties-to-even around 2^24 & 2^53, INT64_MIN/MAX) ---
    (i64.store (i32.const 0x0100) (i64.const 0))
    (i64.store (i32.const 0x0108) (i64.const 1))
    (i64.store (i32.const 0x0110) (i64.const -1))
    (i64.store (i32.const 0x0118) (i64.const 16777217))              ;; 2^24 + 1
    (i64.store (i32.const 0x0120) (i64.const 16777219))              ;; 2^24 + 3
    (i64.store (i32.const 0x0128) (i64.const 0x000000007fffffff))
    (i64.store (i32.const 0x0130) (i64.const 0x0000000080000000))
    (i64.store (i32.const 0x0138) (i64.const 0x00000000ffffffff))
    (i64.store (i32.const 0x0140) (i64.const 0x0000000100000000))
    (i64.store (i32.const 0x0148) (i64.const 0xffffffff7fffffff))
    (i64.store (i32.const 0x0150) (i64.const 0xffffffff80000000))
    (i64.store (i32.const 0x0158) (i64.const 0x001fffffffffffff))    ;; 2^53 - 1
    (i64.store (i32.const 0x0160) (i64.const 0x0020000000000000))    ;; 2^53
    (i64.store (i32.const 0x0168) (i64.const 0x0020000000000001))    ;; 2^53 + 1 (ties-to-even -> 2^53)
    (i64.store (i32.const 0x0170) (i64.const 0x0020000000000002))    ;; 2^53 + 2
    (i64.store (i32.const 0x0178) (i64.const 0x0020000000000003))    ;; 2^53 + 3 (ties-to-even -> 2^53 + 4)
    (i64.store (i32.const 0x0180) (i64.const -9007199254740993))     ;; -(2^53 + 1)
    (i64.store (i32.const 0x0188) (i64.const -9007199254740995))     ;; -(2^53 + 3)
    (i64.store (i32.const 0x0190) (i64.const 0x0040000000000002))    ;; 2^54 + 2 (halfway)
    (i64.store (i32.const 0x0198) (i64.const 0x0040000000000006))    ;; 2^54 + 6 (halfway)
    (i64.store (i32.const 0x01a0) (i64.const 0x7ffffffffffffc00))    ;; 2^63 - 1024 (max exact f64 < 2^63)
    (i64.store (i32.const 0x01a8) (i64.const 0x7ffffffffffffe00))    ;; halfway to 2^63
    (i64.store (i32.const 0x01b0) (i64.const 0x7ffffffffffffffe))
    (i64.store (i32.const 0x01b8) (i64.const 0x7fffffffffffffff))    ;; INT64_MAX
    (i64.store (i32.const 0x01c0) (i64.const 0x8000000000000000))    ;; INT64_MIN
    (i64.store (i32.const 0x01c8) (i64.const 0x8000000000000001))    ;; INT64_MIN + 1
    (i64.store (i32.const 0x01d0) (i64.const 0x8000000000000400))    ;; INT64_MIN + 1024
    (i64.store (i32.const 0x01d8) (i64.const 0xfffffffffffff800))    ;; 2^64 - 2048
    (i64.store (i32.const 0x01e0) (i64.const 0xfffffffffffffc00))    ;; 2^64 - 1024
    (i64.store (i32.const 0x01e8) (i64.const 0xfffffffffffffffe))
    (i64.store (i32.const 0x01f0) (i64.const 0x123456789abcdef0))
    (i64.store (i32.const 0x01f8) (i64.const 0xaaaaaaaaaaaaaaaa))

    ;; --- 40 x f32 boundaries at 0x0200 (stored via exact bit patterns) ---
    (i32.store (i32.const 0x0200) (i32.const 0x00000000))   ;; +0.0
    (i32.store (i32.const 0x0204) (i32.const 0x80000000))   ;; -0.0
    (i32.store (i32.const 0x0208) (i32.const 0x00000001))   ;; +min subnormal (2^-149)
    (i32.store (i32.const 0x020c) (i32.const 0x80000001))   ;; -min subnormal
    (i32.store (i32.const 0x0210) (i32.const 0x007fffff))   ;; +max subnormal
    (i32.store (i32.const 0x0214) (i32.const 0x00800000))   ;; +min normal (2^-126)
    (i32.store (i32.const 0x0218) (i32.const 0x3effffff))   ;; 0.5 - ulp
    (i32.store (i32.const 0x021c) (i32.const 0x3f000000))   ;; +0.5
    (i32.store (i32.const 0x0220) (i32.const 0xbf000000))   ;; -0.5
    (i32.store (i32.const 0x0224) (i32.const 0x3f7fffff))   ;; +0.99999994
    (i32.store (i32.const 0x0228) (i32.const 0xbf7fffff))   ;; -0.99999994 (valid for trunc_u -> 0!)
    (i32.store (i32.const 0x022c) (i32.const 0x3f800000))   ;; +1.0
    (i32.store (i32.const 0x0230) (i32.const 0xbf800000))   ;; -1.0 (out of range for trunc_u)
    (i32.store (i32.const 0x0234) (i32.const 0x3fc00000))   ;; +1.5
    (i32.store (i32.const 0x0238) (i32.const 0xbfc00000))   ;; -1.5
    (i32.store (i32.const 0x023c) (i32.const 0x42280000))   ;; +42.0
    (i32.store (i32.const 0x0240) (i32.const 0xc2280000))   ;; -42.0
    (i32.store (i32.const 0x0244) (i32.const 0x4b000000))   ;; +2^23
    (i32.store (i32.const 0x0248) (i32.const 0x4b800000))   ;; +2^24
    (i32.store (i32.const 0x024c) (i32.const 0x4effffff))   ;; 2^31 - 128 (max valid i32.trunc_f32_s)
    (i32.store (i32.const 0x0250) (i32.const 0x4f000000))   ;; +2^31 (traps i32_s, valid i32_u)
    (i32.store (i32.const 0x0254) (i32.const 0xcf000000))   ;; -2^31 (min valid i32.trunc_f32_s!)
    (i32.store (i32.const 0x0258) (i32.const 0xcf000001))   ;; -2^31 - 256 (traps i32_s, valid i64_s)
    (i32.store (i32.const 0x025c) (i32.const 0x4f7fffff))   ;; 2^32 - 256 (max valid i32.trunc_f32_u)
    (i32.store (i32.const 0x0260) (i32.const 0x4f800000))   ;; +2^32 (traps i32_u, valid i64)
    (i32.store (i32.const 0x0264) (i32.const 0xcf800000))   ;; -2^32
    (i32.store (i32.const 0x0268) (i32.const 0x5effffff))   ;; 2^63 - 2^39 (max valid i64.trunc_f32_s)
    (i32.store (i32.const 0x026c) (i32.const 0x5f000000))   ;; +2^63 (traps i64_s, valid i64_u)
    (i32.store (i32.const 0x0270) (i32.const 0xdf000000))   ;; -2^63 (min valid i64.trunc_f32_s!)
    (i32.store (i32.const 0x0274) (i32.const 0xdf000001))   ;; -2^63 - 2^40 (traps i64_s)
    (i32.store (i32.const 0x0278) (i32.const 0x5f7fffff))   ;; 2^64 - 2^40 (max valid i64.trunc_f32_u)
    (i32.store (i32.const 0x027c) (i32.const 0x5f800000))   ;; +2^64 (traps i64_u)
    (i32.store (i32.const 0x0280) (i32.const 0x7f7fffff))   ;; +FLT_MAX
    (i32.store (i32.const 0x0284) (i32.const 0xff7fffff))   ;; -FLT_MAX
    (i32.store (i32.const 0x0288) (i32.const 0x7f800000))   ;; +Inf
    (i32.store (i32.const 0x028c) (i32.const 0xff800000))   ;; -Inf
    (i32.store (i32.const 0x0290) (i32.const 0x7fc00000))   ;; +qNaN
    (i32.store (i32.const 0x0294) (i32.const 0xffc00000))   ;; -qNaN
    (i32.store (i32.const 0x0298) (i32.const 0x40490fdb))   ;; +pi
    (i32.store (i32.const 0x029c) (i32.const 0xc0490fdb))   ;; -pi

    ;; --- 40 x f64 boundaries at 0x0300 (stored via exact IEEE-754 bit patterns) ---
    (i64.store (i32.const 0x0300) (i64.const 0x0000000000000000))   ;; +0.0
    (i64.store (i32.const 0x0308) (i64.const 0x8000000000000000))   ;; -0.0
    (i64.store (i32.const 0x0310) (i64.const 0x0000000000000001))   ;; +min f64 subnormal
    (i64.store (i32.const 0x0318) (i64.const 0x8000000000000001))   ;; -min f64 subnormal (demotes to -0.0!)
    (i64.store (i32.const 0x0320) (i64.const 0x36a0000000000000))   ;; 2^-149 (min f32 subnormal)
    (i64.store (i32.const 0x0328) (i64.const 0x3690000000000001))   ;; just above 2^-150 (rounds up to min f32 subnormal)
    (i64.store (i32.const 0x0330) (i64.const 0x380fffffe0000000))   ;; f32 max subnormal boundary
    (i64.store (i32.const 0x0338) (i64.const 0x3810000000000000))   ;; 2^-126 (min f32 normal)
    (i64.store (i32.const 0x0340) (i64.const 0xbfefffffffffffff))   ;; -0.9999999999999999 (valid trunc_u -> 0!)
    (i64.store (i32.const 0x0348) (i64.const 0xbff0000000000000))   ;; -1.0
    (i64.store (i32.const 0x0350) (i64.const 0x3ff0000000000000))   ;; +1.0
    (i64.store (i32.const 0x0358) (i64.const 0x3ff0000010000000))   ;; 1.0 + 2^-24 (f32 halfway -> even)
    (i64.store (i32.const 0x0360) (i64.const 0x3ff0000030000000))   ;; 1.0 + 3*2^-24 (f32 halfway -> even)
    (i64.store (i32.const 0x0368) (i64.const 0x41dfffffffc00000))   ;; +2147483647.0
    (i64.store (i32.const 0x0370) (i64.const 0x41dfffffffffffff))   ;; +2147483647.9999998 (max valid i32.trunc_f64_s!)
    (i64.store (i32.const 0x0378) (i64.const 0x41e0000000000000))   ;; +2147483648.0 (traps i32_s)
    (i64.store (i32.const 0x0380) (i64.const 0xc1e0000000000000))   ;; -2147483648.0 (valid i32_s)
    (i64.store (i32.const 0x0388) (i64.const 0xc1e00000001fffff))   ;; -2147483648.9999995 (valid i32_s -> INT32_MIN!)
    (i64.store (i32.const 0x0390) (i64.const 0xc1e0000000200000))   ;; -2147483649.0 (traps i32_s)
    (i64.store (i32.const 0x0398) (i64.const 0x41efffffffffffff))   ;; +4294967295.9999995 (max valid i32.trunc_f64_u!)
    (i64.store (i32.const 0x03a0) (i64.const 0x41f0000000000000))   ;; +4294967296.0 (traps i32_u)
    (i64.store (i32.const 0x03a8) (i64.const 0x4330000000000000))   ;; +2^52
    (i64.store (i32.const 0x03b0) (i64.const 0x4340000000000000))   ;; +2^53
    (i64.store (i32.const 0x03b8) (i64.const 0x43dfffffffffffff))   ;; 2^63 - 1024 (max valid i64.trunc_f64_s!)
    (i64.store (i32.const 0x03c0) (i64.const 0x43e0000000000000))   ;; +2^63 (traps i64_s, valid i64_u)
    (i64.store (i32.const 0x03c8) (i64.const 0xc3e0000000000000))   ;; -2^63 (min valid i64.trunc_f64_s!)
    (i64.store (i32.const 0x03d0) (i64.const 0xc3e0000000000001))   ;; -2^63 - 2048 (traps i64_s)
    (i64.store (i32.const 0x03d8) (i64.const 0x43efffffffffffff))   ;; 2^64 - 2048 (max valid i64.trunc_f64_u!)
    (i64.store (i32.const 0x03e0) (i64.const 0x43f0000000000000))   ;; +2^64 (traps i64_u)
    (i64.store (i32.const 0x03e8) (i64.const 0x47efffffe0000000))   ;; FLT_MAX exact in f64
    (i64.store (i32.const 0x03f0) (i64.const 0x47effffff0000000))   ;; halfway above FLT_MAX (demotes to +Inf!)
    (i64.store (i32.const 0x03f8) (i64.const 0xc7effffff0000000))   ;; halfway below -FLT_MAX (demotes to -Inf!)
    (i64.store (i32.const 0x0400) (i64.const 0x7fefffffffffffff))   ;; +DBL_MAX
    (i64.store (i32.const 0x0408) (i64.const 0xffefffffffffffff))   ;; -DBL_MAX
    (i64.store (i32.const 0x0410) (i64.const 0x7ff0000000000000))   ;; +Inf
    (i64.store (i32.const 0x0418) (i64.const 0xfff0000000000000))   ;; -Inf
    (i64.store (i32.const 0x0420) (i64.const 0x7ff8000000000000))   ;; +qNaN
    (i64.store (i32.const 0x0428) (i64.const 0xfff8000000000000))   ;; -qNaN
    (i64.store (i32.const 0x0430) (i64.const 0x400921fb54442d18))   ;; +pi
    (i64.store (i32.const 0x0438) (i64.const 0xc00921fb54442d18))   ;; -pi
  )

  ;; ----------------------------------------------------------------------------
  ;; Exercise integer wrap/extend and all 8 int-to-float conversions on (v32, v64)
  ;; ----------------------------------------------------------------------------
  (func $exercise_int_convs (param $v32 i32) (param $v64 i64) (param $acc i64) (result i64)
    (local $w i32)
    (local $es i64)
    (local $eu i64)
    (local $f32_i32s f32)
    (local $f32_i32u f32)
    (local $f32_i64s f32)
    (local $f32_i64u f32)
    (local $f64_i32s f64)
    (local $f64_i32u f64)
    (local $f64_i64s f64)
    (local $f64_i64u f64)
    (local $err i64)

    ;; 1. i32.wrap_i64
    (local.set $w (i32.wrap_i64 (local.get $v64)))
    ;; 2. i64.extend_i32_s & 3. i64.extend_i32_u
    (local.set $es (i64.extend_i32_s (local.get $v32)))
    (local.set $eu (i64.extend_i32_u (local.get $v32)))

    ;; Invariant: wrap(extend_s(x)) == x and wrap(extend_u(x)) == x
    (if (i32.or (i32.ne (i32.wrap_i64 (local.get $es)) (local.get $v32))
                (i32.ne (i32.wrap_i64 (local.get $eu)) (local.get $v32)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
    )

    ;; 4..7: f32.convert_i32_s/u, f32.convert_i64_s/u
    (local.set $f32_i32s (f32.convert_i32_s (local.get $v32)))
    (local.set $f32_i32u (f32.convert_i32_u (local.get $v32)))
    (local.set $f32_i64s (f32.convert_i64_s (local.get $v64)))
    (local.set $f32_i64u (f32.convert_i64_u (local.get $v64)))

    ;; 8..11: f64.convert_i32_s/u, f64.convert_i64_s/u
    (local.set $f64_i32s (f64.convert_i32_s (local.get $v32)))
    (local.set $f64_i32u (f64.convert_i32_u (local.get $v32)))
    (local.set $f64_i64s (f64.convert_i64_s (local.get $v64)))
    (local.set $f64_i64u (f64.convert_i64_u (local.get $v64)))

    ;; Exact lossless round-trip invariant: every i32 survives f64 -> i32 exactly!
    (if (i32.ne (i32.trunc_f64_s (local.get $f64_i32s)) (local.get $v32))
      (then (local.set $err (i64.or (local.get $err) (i64.const 2))))
    )
    (if (i32.ne (i32.trunc_f64_u (local.get $f64_i32u)) (local.get $v32))
      (then (local.set $err (i64.or (local.get $err) (i64.const 4))))
    )

    ;; Mix all conversion outputs into $acc
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $w))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.xor (local.get $es) (local.get $eu))))
    (local.set $acc (call $mix64 (local.get $acc)
      (i64.or (i64.shl (i64.extend_i32_u (call $bits_f32 (local.get $f32_i32s))) (i64.const 32))
              (i64.extend_i32_u (call $bits_f32 (local.get $f32_i32u))))))
    (local.set $acc (call $mix64 (local.get $acc)
      (i64.or (i64.shl (i64.extend_i32_u (call $bits_f32 (local.get $f32_i64s))) (i64.const 32))
              (i64.extend_i32_u (call $bits_f32 (local.get $f32_i64u))))))
    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $f64_i32s))))
    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $f64_i32u))))
    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $f64_i64s))))
    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $f64_i64u))))
    (call $mix64 (local.get $acc) (i64.shl (local.get $err) (i64.const 56)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exercise f32 truncations, promote_f32, demote_f64 round-trip & reinterprets
  ;; ----------------------------------------------------------------------------
  (func $exercise_f32_convs (param $bits i32) (param $acc i64) (result i64)
    (local $x f32)
    (local $prom f64)
    (local $back f32)
    (local $t32s i32)
    (local $t32u i32)
    (local $t64s i64)
    (local $t64u i64)
    (local $err i64)

    ;; f32.reinterpret_i32
    (local.set $x (f32.reinterpret_i32 (local.get $bits)))

    ;; f64.promote_f32 and f32.demote_f64 lossless round-trip on non-NaN f32
    (local.set $prom (f64.promote_f32 (local.get $x)))
    (local.set $back (f32.demote_f64 (local.get $prom)))
    (if (f32.eq (local.get $x) (local.get $x))
      (then
        (if (i32.ne (i32.reinterpret_f32 (local.get $back)) (local.get $bits))
          (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
        )
      )
    )

    ;; Trap-safe i32.trunc_f32_s: valid iff -2^31 <= x < 2^31
    (if (i32.and (f32.ge (local.get $x) (f32.const -2147483648.0))
                 (f32.lt (local.get $x) (f32.const 2147483648.0)))
      (then (local.set $t32s (i32.trunc_f32_s (local.get $x))))
      (else (local.set $t32s (i32.const 0x71000001)))
    )

    ;; Trap-safe i32.trunc_f32_u: valid iff -1.0 < x < 2^32
    (if (i32.and (f32.gt (local.get $x) (f32.const -1.0))
                 (f32.lt (local.get $x) (f32.const 4294967296.0)))
      (then (local.set $t32u (i32.trunc_f32_u (local.get $x))))
      (else (local.set $t32u (i32.const 0x72000002)))
    )

    ;; Trap-safe i64.trunc_f32_s: valid iff -2^63 <= x < 2^63
    (if (i32.and (f32.ge (local.get $x) (f32.const -9223372036854775808.0))
                 (f32.lt (local.get $x) (f32.const 9223372036854775808.0)))
      (then (local.set $t64s (i64.trunc_f32_s (local.get $x))))
      (else (local.set $t64s (i64.const 0x7300000000000003)))
    )

    ;; Trap-safe i64.trunc_f32_u: valid iff -1.0 < x < 2^64
    (if (i32.and (f32.gt (local.get $x) (f32.const -1.0))
                 (f32.lt (local.get $x) (f32.const 18446744073709551616.0)))
      (then (local.set $t64u (i64.trunc_f32_u (local.get $x))))
      (else (local.set $t64u (i64.const 0x7400000000000004)))
    )

    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $prom))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (call $bits_f32 (local.get $back)))))
    (local.set $acc (call $mix64 (local.get $acc)
      (i64.or (i64.shl (i64.extend_i32_u (local.get $t32s)) (i64.const 32))
              (i64.extend_i32_u (local.get $t32u)))))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $t64s)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $t64u)))
    (call $mix64 (local.get $acc) (i64.shl (local.get $err) (i64.const 56)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exercise f64 truncations, f32.demote_f64 & f64/i64 reinterprets
  ;; ----------------------------------------------------------------------------
  (func $exercise_f64_convs (param $bits i64) (param $acc i64) (result i64)
    (local $x f64)
    (local $dem f32)
    (local $t32s i32)
    (local $t32u i32)
    (local $t64s i64)
    (local $t64u i64)

    ;; f64.reinterpret_i64
    (local.set $x (f64.reinterpret_i64 (local.get $bits)))

    ;; f32.demote_f64 (tests ties-to-even, subnormal rounding, underflow to -0.0, overflow to +/-Inf)
    (local.set $dem (f32.demote_f64 (local.get $x)))

    ;; Trap-safe i32.trunc_f64_s: valid iff -2147483649.0 < x < 2147483648.0
    (if (i32.and (f64.gt (local.get $x) (f64.const -2147483649.0))
                 (f64.lt (local.get $x) (f64.const 2147483648.0)))
      (then (local.set $t32s (i32.trunc_f64_s (local.get $x))))
      (else (local.set $t32s (i32.const 0x61000001)))
    )

    ;; Trap-safe i32.trunc_f64_u: valid iff -1.0 < x < 4294967296.0
    (if (i32.and (f64.gt (local.get $x) (f64.const -1.0))
                 (f64.lt (local.get $x) (f64.const 4294967296.0)))
      (then (local.set $t32u (i32.trunc_f64_u (local.get $x))))
      (else (local.set $t32u (i32.const 0x62000002)))
    )

    ;; Trap-safe i64.trunc_f64_s: valid iff -2^63 <= x < 2^63
    (if (i32.and (f64.ge (local.get $x) (f64.const -9223372036854775808.0))
                 (f64.lt (local.get $x) (f64.const 9223372036854775808.0)))
      (then (local.set $t64s (i64.trunc_f64_s (local.get $x))))
      (else (local.set $t64s (i64.const 0x6300000000000003)))
    )

    ;; Trap-safe i64.trunc_f64_u: valid iff -1.0 < x < 2^64
    (if (i32.and (f64.gt (local.get $x) (f64.const -1.0))
                 (f64.lt (local.get $x) (f64.const 18446744073709551616.0)))
      (then (local.set $t64u (i64.trunc_f64_u (local.get $x))))
      (else (local.set $t64u (i64.const 0x6400000000000004)))
    )

    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (call $bits_f32 (local.get $dem)))))
    (local.set $acc (call $mix64 (local.get $acc) (call $bits_f64 (local.get $x))))
    (local.set $acc (call $mix64 (local.get $acc)
      (i64.or (i64.shl (i64.extend_i32_u (local.get $t32s)) (i64.const 32))
              (i64.extend_i32_u (local.get $t32u)))))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $t64s)))
    (call $mix64 (local.get $acc) (local.get $t64u))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point:
  ;; Sweeps all boundary matrices + ULP / integer deltas [-31..+32] (64 rounds)
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $round i32)
    (local $delta32 i32)
    (local $delta64 i64)
    (local $i i32)
    (local $v32 i32)
    (local $v64 i64)

    (call $init_tables)
    (local.set $acc (i64.const 0xbb67ae8584caa73b))

    (local.set $round (i32.const 0))
    (loop $L_rounds
      ;; Signed neighborhood delta: round 0 is exact (delta=0); rounds 1..63 sweep [-31..+31]
      (local.set $delta32
        (if (result i32) (i32.eqz (local.get $round))
          (then (i32.const 0))
          (else (i32.sub (local.get $round) (i32.const 32)))
        )
      )
      (local.set $delta64 (i64.extend_i32_s (local.get $delta32)))

      ;; 1. Sweep 32 i32/i64 boundary pairs with integer wrap/extend/convert ops
      (local.set $i (i32.const 0))
      (loop $L_int
        (local.set $v32 (i32.add (i32.load (i32.shl (local.get $i) (i32.const 2))) (local.get $delta32)))
        (local.set $v64 (i64.add (i64.load (i32.add (i32.const 0x0100) (i32.shl (local.get $i) (i32.const 3)))) (local.get $delta64)))
        (local.set $acc (call $exercise_int_convs (local.get $v32) (local.get $v64) (local.get $acc)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $L_int (i32.lt_u (local.get $i) (i32.const 32)))
      )

      ;; 2. Sweep 40 f32 boundaries with ULP bit perturbation
      (local.set $i (i32.const 0))
      (loop $L_f32
        (local.set $v32 (i32.add (i32.load (i32.add (i32.const 0x0200) (i32.shl (local.get $i) (i32.const 2)))) (local.get $delta32)))
        (local.set $acc (call $exercise_f32_convs (local.get $v32) (local.get $acc)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $L_f32 (i32.lt_u (local.get $i) (i32.const 40)))
      )

      ;; 3. Sweep 40 f64 boundaries with ULP bit perturbation
      (local.set $i (i32.const 0))
      (loop $L_f64
        (local.set $v64 (i64.add (i64.load (i32.add (i32.const 0x0300) (i32.shl (local.get $i) (i32.const 3)))) (local.get $delta64)))
        (local.set $acc (call $exercise_f64_convs (local.get $v64) (local.get $acc)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $L_f64 (i32.lt_u (local.get $i) (i32.const 40)))
      )

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $L_rounds (i32.lt_u (local.get $round) (i32.const 64)))
    )

    (local.get $acc)
  )
)

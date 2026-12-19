(module
  ;; ===========================================================================
  ;; ieee754-f64-corner-probe (Wasm 1.0 MVP)
  ;;
  ;; Exact IEEE-754 binary64 corner-case probe validating:
  ;;   - Exact i64.reinterpret_f64 <-> f64.reinterpret_i64 round-trips & memory
  ;;     load/store preservation across sNaN/qNaN payloads, denormals, and +-0.0
  ;;   - Bit-exact f64.abs, f64.neg, f64.copysign
  ;;   - Unary f64.ceil, f64.floor, f64.trunc, f64.nearest (ties-to-even), f64.sqrt
  ;;   - All-pairs 64x64 matrix for min/max NaN propagation, -0.0/+0.0 ordering,
  ;;     add/sub/mul/div, and all 6 IEEE-754 comparisons
  ;;   - Full 1,080-step denormal exponent descent (2^0 -> 2^-1074 -> +-0.0)
  ;;   - Knuth TwoSum & Dekker/Veltkamp Error-Free Transformations (EFT) probing
  ;;     strict 53-bit binary64 rounding fidelity
  ;;   - i64 <-> f64 ties-to-even and f64.promote_f32 subnormal promotion
  ;;
  ;; NaN determinism note:
  ;;   Bitwise ops (abs, neg, copysign, reinterpret, memory load/store) are
  ;;   hashed bit-for-bit raw (Wasm spec guarantees payload preservation).
  ;;   Arithmetic/rounding/min/max/sqrt ops canonicalize any NaN (x != x) to
  ;;   0x7ff8000000000000 while hashing exact raw bits for all non-NaN values
  ;;   (including -0.0 vs +0.0, all 52-bit denormals, and +-Inf).
  ;; ===========================================================================

  (memory 1)

  ;; 64 canonical IEEE-754 f64 bit patterns (little-endian u64 at offset 0..511)
  (data (i32.const 0)
    ;;  0.. 1: +0.0, -0.0
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80"
    ;;  2.. 3: +min_subnormal (2^-1074), -min_subnormal
    "\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\80"
    ;;  4.. 5: +2*min_sub, -2*min_sub
    "\02\00\00\00\00\00\00\00\02\00\00\00\00\00\00\80"
    ;;  6.. 7: +0x0000000100000000, +half_max_sub (0x0008000000000000)
    "\00\00\00\00\01\00\00\00\00\00\00\00\00\00\08\00"
    ;;  8.. 9: -half_max_sub, +0x000aaaaaaaaaaaaa
    "\00\00\00\00\00\00\08\80\aa\aa\aa\aa\aa\aa\0a\00"
    ;; 10..11: +max_subnormal, -max_subnormal
    "\ff\ff\ff\ff\ff\ff\0f\00\ff\ff\ff\ff\ff\ff\0f\80"
    ;; 12..13: +min_normal (2^-1022), -min_normal
    "\00\00\00\00\00\00\10\00\00\00\00\00\00\00\10\80"
    ;; 14..15: +min_normal+1ulp, +2^-512
    "\01\00\00\00\00\00\10\00\00\00\00\00\00\00\f0\1f"
    ;; 16..17: +2^-511, +0.5-1ulp
    "\00\00\00\00\00\00\00\20\ff\ff\ff\ff\ff\ff\df\3f"
    ;; 18..19: +0.5, +0.5+1ulp
    "\00\00\00\00\00\00\e0\3f\01\00\00\00\00\00\e0\3f"
    ;; 20..21: -0.5+1ulp, -0.5
    "\ff\ff\ff\ff\ff\ff\df\bf\00\00\00\00\00\00\e0\bf"
    ;; 22..23: -0.5-1ulp, +1.0-eps/2
    "\01\00\00\00\00\00\e0\bf\ff\ff\ff\ff\ff\ff\ef\3f"
    ;; 24..25: +1.0, +1.0+eps
    "\00\00\00\00\00\00\f0\3f\01\00\00\00\00\00\f0\3f"
    ;; 26..27: -1.0+eps/2, -1.0
    "\ff\ff\ff\ff\ff\ff\ef\bf\00\00\00\00\00\00\f0\bf"
    ;; 28..29: -1.0-eps, +1.5
    "\01\00\00\00\00\00\f0\bf\00\00\00\00\00\00\f8\3f"
    ;; 30..31: -1.5, +2.0
    "\00\00\00\00\00\00\f8\bf\00\00\00\00\00\00\00\40"
    ;; 32..33: -2.0, +2.5
    "\00\00\00\00\00\00\00\c0\00\00\00\00\00\00\04\40"
    ;; 34..35: -2.5, +3.5
    "\00\00\00\00\00\00\04\c0\00\00\00\00\00\00\0c\40"
    ;; 36..37: -3.5, +pi
    "\00\00\00\00\00\00\0c\c0\18\2d\44\54\fb\21\09\40"
    ;; 38..39: -pi, +2^51+0.5
    "\18\2d\44\54\fb\21\09\c0\01\00\00\00\00\00\20\43"
    ;; 40..41: +2^51+1.5, -2^51-0.5
    "\03\00\00\00\00\00\20\43\01\00\00\00\00\00\20\c3"
    ;; 42..43: +2^52-0.5, +2^52
    "\ff\ff\ff\ff\ff\ff\2f\43\00\00\00\00\00\00\30\43"
    ;; 44..45: +2^52+1, +2^53-1
    "\01\00\00\00\00\00\30\43\ff\ff\ff\ff\ff\ff\3f\43"
    ;; 46..47: +2^53, -2^53
    "\00\00\00\00\00\00\40\43\00\00\00\00\00\00\40\c3"
    ;; 48..49: +2^63-1024, +2^63
    "\ff\ff\ff\ff\ff\ff\df\43\00\00\00\00\00\00\e0\43"
    ;; 50..51: -2^63, near sqrt(DBL_MAX)
    "\00\00\00\00\00\00\e0\c3\ff\ff\ff\ff\ff\ff\ef\5f"
    ;; 52..53: +DBL_MAX/2, +DBL_MAX
    "\ff\ff\ff\ff\ff\ff\df\7f\ff\ff\ff\ff\ff\ff\ef\7f"
    ;; 54..55: -DBL_MAX, +Inf
    "\ff\ff\ff\ff\ff\ff\ef\ff\00\00\00\00\00\00\f0\7f"
    ;; 56..57: -Inf, +qNaN canon
    "\00\00\00\00\00\00\f0\ff\00\00\00\00\00\00\f8\7f"
    ;; 58..59: -qNaN canon, +qNaN payload
    "\00\00\00\00\00\00\f8\ff\01\00\00\00\00\00\f8\7f"
    ;; 60..61: -qNaN payload (0xfff8deadbeefcafe), +sNaN min
    "\fe\ca\ef\be\ad\de\f8\ff\01\00\00\00\00\00\f0\7f"
    ;; 62..63: -sNaN min, -sNaN alternating (0xfff5a5a5a5a5a5a5)
    "\01\00\00\00\00\00\f0\ff\a5\a5\a5\a5\a5\a5\f5\ff"
  )

  ;; FNV-1a 64-bit mixing step for a 64-bit value (two 32-bit folds for strong avalanche)
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local.set $h
      (i64.mul
        (i64.xor (local.get $h) (i64.and (local.get $v) (i64.const 0xffffffff)))
        (i64.const 0x100000001b3)))
    (i64.mul
      (i64.xor (local.get $h) (i64.shr_u (local.get $v) (i64.const 32)))
      (i64.const 0x100000001b3))
  )

  ;; Canonicalize arithmetic NaN to 0x7ff8000000000000 while preserving exact raw bits
  ;; for all non-NaN values (including -0.0 vs +0.0, all denormals, +-Inf).
  (func $canon_f64 (param $x f64) (result i64)
    (select
      (i64.const 0x7ff8000000000000)
      (i64.reinterpret_f64 (local.get $x))
      (f64.ne (local.get $x) (local.get $x))
    )
  )

  ;; Probe 1: Bit-exact i64.reinterpret_f64 round-trips, abs/neg/copysign, and unary math
  (func $probe_reinterpret_and_unary (param $h i64) (result i64)
    (local $i i32)
    (local $bits i64)
    (local $x f64)
    (local $rng i64)

    (local.set $i (i32.const 0))
    (loop $tbl
      (local.set $bits (i64.load (i32.shl (local.get $i) (i32.const 3))))
      (local.set $x (f64.reinterpret_i64 (local.get $bits)))

      ;; Round-trip through linear memory as f64 -> i64 (verifies sNaN payloads not quieted)
      (f64.store (i32.const 0x400) (local.get $x))
      (local.set $h (call $mix64 (local.get $h) (i64.load (i32.const 0x400))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.load (i32.const 0x400)))))

      ;; Bit-exact abs / neg
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.abs (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.neg (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.neg (f64.abs (local.get $x))))))

      ;; Unary rounding & sqrt
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.ceil (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.floor (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.trunc (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.nearest (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sqrt (local.get $x)))))

      ;; Safe trunc to i64_s and i64_u within exact Wasm non-trapping bounds
      (if (i32.and
            (f64.ge (local.get $x) (f64.const -9223372036854775808.0))
            (f64.lt (local.get $x) (f64.const 9223372036854775808.0)))
        (then
          (local.set $h (call $mix64 (local.get $h) (i64.trunc_f64_s (local.get $x))))
        )
      )
      (if (i32.and
            (f64.gt (local.get $x) (f64.const -1.0))
            (f64.lt (local.get $x) (f64.const 18446744073709551616.0)))
        (then
          (local.set $h (call $mix64 (local.get $h) (i64.trunc_f64_u (local.get $x))))
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $tbl (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; 512 SplitMix64-generated sNaN/qNaN/denormal bit patterns through reinterpret + copysign
    (local.set $rng (i64.const 0x9e3779b97f4a7c15))
    (local.set $i (i32.const 0))
    (loop $nan_rt
      (local.set $rng (i64.add (local.get $rng) (i64.const 0x9e3779b97f4a7c15)))
      (local.set $bits
        (i64.mul
          (i64.xor (local.get $rng) (i64.shr_u (local.get $rng) (i64.const 30)))
          (i64.const 0xbf58476d1ce4e5b9)))
      ;; Alternate between arbitrary NaNs (exp=0x7ff, payload!=0) and arbitrary denormals (exp=0)
      (if (i32.and (local.get $i) (i32.const 1))
        (then
          (local.set $bits (i64.or (i64.or (local.get $bits) (i64.const 0x7ff0000000000000)) (i64.const 1)))
        )
        (else
          (local.set $bits (i64.and (local.get $bits) (i64.const 0x800fffffffffffff)))
        )
      )
      (local.set $x (f64.reinterpret_i64 (local.get $bits)))
      (f64.store (i32.const 0x408) (local.get $x))
      (local.set $x (f64.load (i32.const 0x408)))

      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.abs (local.get $x)))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.neg (local.get $x)))))
      (local.set $h
        (call $mix64
          (local.get $h)
          (i64.reinterpret_f64
            (f64.copysign
              (local.get $x)
              (f64.reinterpret_i64 (i64.xor (local.get $bits) (i64.const 0x8000000000000000)))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $nan_rt (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $h)
  )

  ;; Probe 2: All-pairs 64x64 binary matrix (copysign, min, max, add, sub, mul, div, 6 cmps)
  (func $probe_binary_matrix (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $a f64)
    (local $b f64)
    (local $cmp i32)

    (local.set $i (i32.const 0))
    (loop $outer
      (local.set $a (f64.load (i32.shl (local.get $i) (i32.const 3))))
      (local.set $j (i32.const 0))
      (loop $inner
        (local.set $b (f64.load (i32.shl (local.get $j) (i32.const 3))))

        ;; copysign is bit-exact for all inputs including sNaN/qNaN payloads
        (local.set $h
          (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.copysign (local.get $a) (local.get $b)))))

        ;; min/max: checks NaN propagation and min(-0.0, +0.0) == -0.0, max(-0.0, +0.0) == +0.0
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.min (local.get $a) (local.get $b)))))
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.max (local.get $a) (local.get $b)))))

        ;; Four IEEE-754 binary64 arithmetic ops
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.add (local.get $a) (local.get $b)))))
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sub (local.get $a) (local.get $b)))))
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.mul (local.get $a) (local.get $b)))))
        (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.div (local.get $a) (local.get $b)))))

        ;; Pack all 6 IEEE-754 comparisons
        (local.set $cmp
          (i32.or
            (i32.or
              (f64.eq (local.get $a) (local.get $b))
              (i32.shl (f64.ne (local.get $a) (local.get $b)) (i32.const 1)))
            (i32.or
              (i32.or
                (i32.shl (f64.lt (local.get $a) (local.get $b)) (i32.const 2))
                (i32.shl (f64.gt (local.get $a) (local.get $b)) (i32.const 3)))
              (i32.or
                (i32.shl (f64.le (local.get $a) (local.get $b)) (i32.const 4))
                (i32.shl (f64.ge (local.get $a) (local.get $b)) (i32.const 5))))))
        (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $cmp))))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $inner (i32.lt_u (local.get $j) (i32.const 64)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $outer (i32.lt_u (local.get $i) (i32.const 64)))
    )

    (local.get $h)
  )

  ;; Probe 3: Full 1,080-step denormal descent (2^0 -> 2^-1022 -> 2^-1074 -> +-0.0)
  (func $probe_denormal_descent (param $h i64) (result i64)
    (local $step i32)
    (local $pos f64)
    (local $neg f64)
    (local $t f64)
    (local $m i64)

    (local.set $pos (f64.const 1.0))
    (local.set $neg (f64.const -1.0))
    (local.set $step (i32.const 0))
    (loop $descent
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $pos))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $neg))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sqrt (local.get $pos)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.ceil (local.get $pos)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.floor (local.get $neg)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.nearest (local.get $neg)))))
      (local.set $t (f64.mul (local.get $pos) (f64.const 1.5)))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sub (local.get $t) (local.get $pos)))))

      (local.set $pos (f64.mul (local.get $pos) (f64.const 0.5)))
      (local.set $neg (f64.mul (local.get $neg) (f64.const 0.5)))

      (local.set $step (i32.add (local.get $step) (i32.const 1)))
      (br_if $descent (i32.lt_u (local.get $step) (i32.const 1080)))
    )

    ;; Walk 52 single-bit and composite denormal patterns
    (local.set $step (i32.const 0))
    (loop $bits52
      (local.set $m (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $step))))
      (local.set $pos (f64.reinterpret_i64 (local.get $m)))
      (local.set $neg (f64.reinterpret_i64 (i64.or (local.get $m) (i64.const 0x8000000000000000))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sqrt (local.get $pos)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.div (local.get $pos) (f64.const 3.0)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.add (local.get $pos) (local.get $neg)))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.sub (local.get $neg) (local.get $pos)))))

      (local.set $step (i32.add (local.get $step) (i32.const 1)))
      (br_if $bits52 (i32.lt_u (local.get $step) (i32.const 52)))
    )

    (local.get $h)
  )

  ;; Probe 4: Knuth TwoSum & Dekker/Veltkamp Error-Free Transformations (strict 53-bit precision)
  (func $probe_eft_precision (param $h i64) (result i64)
    (local $i i32)
    (local $a f64)
    (local $b f64)
    (local $s f64)
    (local $v f64)
    (local $err f64)
    (local $c f64)
    (local $ah f64)
    (local $al f64)
    (local $bh f64)
    (local $bl f64)
    (local $p f64)
    (local $pe f64)
    (local $acc f64)
    (local $comp f64)

    ;; Veltkamp split constant for binary64: 2^27 + 1 = 134217729.0
    (local.set $acc (f64.const 0.0))
    (local.set $comp (f64.const 0.0))
    (local.set $i (i32.const 1))
    (loop $eft_loop
      ;; Ill-conditioned magnitudes exercising cancellation & rounding bits
      (local.set $a
        (f64.add
          (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 1e12))
          (f64.div (f64.const 1.0) (f64.convert_i32_u (i32.add (local.get $i) (i32.const 2))))))
      (local.set $b
        (f64.sub
          (f64.div (f64.const 3.141592653589793) (f64.convert_i32_u (local.get $i)))
          (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 1e12))))

      ;; Knuth TwoSum(a, b) -> (s, err) where a + b = s + err exactly
      (local.set $s (f64.add (local.get $a) (local.get $b)))
      (local.set $v (f64.sub (local.get $s) (local.get $a)))
      (local.set $err
        (f64.add
          (f64.sub (local.get $a) (f64.sub (local.get $s) (local.get $v)))
          (f64.sub (local.get $b) (local.get $v))))

      ;; Accumulate with compensated summation
      (local.set $acc (f64.add (local.get $acc) (local.get $s)))
      (local.set $comp (f64.add (local.get $comp) (local.get $err)))

      ;; Dekker TwoProd(s, err) via Veltkamp splitting
      (local.set $c (f64.mul (f64.const 134217729.0) (local.get $s)))
      (local.set $ah (f64.sub (local.get $c) (f64.sub (local.get $c) (local.get $s))))
      (local.set $al (f64.sub (local.get $s) (local.get $ah)))

      (local.set $c (f64.mul (f64.const 134217729.0) (local.get $err)))
      (local.set $bh (f64.sub (local.get $c) (f64.sub (local.get $c) (local.get $err))))
      (local.set $bl (f64.sub (local.get $err) (local.get $bh)))

      (local.set $p (f64.mul (local.get $s) (local.get $err)))
      (local.set $pe
        (f64.add
          (f64.add
            (f64.add
              (f64.sub (f64.mul (local.get $ah) (local.get $bh)) (local.get $p))
              (f64.mul (local.get $ah) (local.get $bl)))
            (f64.mul (local.get $al) (local.get $bh)))
          (f64.mul (local.get $al) (local.get $bl))))

      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $s))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $err))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $p))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (local.get $pe))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $eft_loop (i32.le_u (local.get $i) (i32.const 512)))
    )

    (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.add (local.get $acc) (local.get $comp)))))
    (local.get $h)
  )

  ;; Probe 5: i64 -> f64 53-bit ties-to-even boundaries & f64.promote_f32 subnormals
  (func $probe_conversions (param $h i64) (result i64)
    (local $i i32)
    (local $v64 i64)
    (local $f32bits i32)

    (local.set $i (i32.const 0))
    (loop $conv64
      ;; Around 2^54 where ULP is 4 and ties-to-even rounds half-way integers
      (local.set $v64 (i64.add (i64.const 0x0040000000000000) (i64.extend_i32_u (local.get $i))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.convert_i64_s (local.get $v64)))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.convert_i64_u (local.get $v64)))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.convert_i64_s (i64.sub (i64.const 0) (local.get $v64))))))

      ;; Near u64::MAX
      (local.set $v64 (i64.sub (i64.const 0xffffffffffffffff) (i64.extend_i32_u (local.get $i))))
      (local.set $h (call $mix64 (local.get $h) (i64.reinterpret_f64 (f64.convert_i64_u (local.get $v64)))))

      ;; Promote f32 subnormals and boundary normals to f64
      (local.set $f32bits (i32.add (i32.mul (local.get $i) (i32.const 16381)) (i32.const 1)))
      (local.set $f32bits (i32.and (local.get $f32bits) (i32.const 0x00ffffff)))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.promote_f32 (f32.reinterpret_i32 (local.get $f32bits))))))
      (local.set $h (call $mix64 (local.get $h) (call $canon_f64 (f64.promote_f32 (f32.reinterpret_i32 (i32.or (local.get $f32bits) (i32.const 0x80000000)))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $conv64 (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $h)
  )

  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $round i32)

    ;; FNV-1a 64-bit offset basis
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Execute 2 full verification sweeps
    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $h (call $probe_reinterpret_and_unary (local.get $h)))
      (local.set $h (call $probe_binary_matrix (local.get $h)))
      (local.set $h (call $probe_denormal_descent (local.get $h)))
      (local.set $h (call $probe_eft_precision (local.get $h)))
      (local.set $h (call $probe_conversions (local.get $h)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 2)))
    )

    (local.get $h)
  )
)

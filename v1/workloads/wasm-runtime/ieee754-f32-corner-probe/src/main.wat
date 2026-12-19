(module
  ;; ===========================================================================
  ;; ieee754-f32-corner-probe (Wasm 1.0 MVP)
  ;;
  ;; Exact IEEE-754 binary32 corner-case probe exercising:
  ;;   - Bit-exact unary & sign ops: f32.abs, f32.neg, f32.copysign,
  ;;     f32.reinterpret_i32 / i32.reinterpret_f32 (preserving sNaN/qNaN payloads)
  ;;   - Unary rounding & root ops: f32.ceil, f32.floor, f32.trunc,
  ;;     f32.nearest (ties-to-even), f32.sqrt across signed zeros, subnormals,
  ;;     ULP boundaries, and NaNs
  ;;   - Binary arithmetic & IEEE-754 min/max/comparisons over a 64x64 canonical
  ;;     corner-case matrix (4,096 pairs)
  ;;   - Subnormal gradual-underflow exponent ladder (2^0 -> 2^-149 -> +0/-0)
  ;;   - Half-integer ties-to-even sweep (-64.5..+64.5 at 0.25 & +-1 ULP steps)
  ;;   - Integer <-> f32 & f64 -> f32 demotion boundary conversions
  ;;
  ;; NaN determinism note:
  ;;   Per Wasm 1.0 spec, bit-manipulation ops (abs, neg, copysign, reinterpret)
  ;;   have completely deterministic NaN bit patterns and are hashed raw.
  ;;   Arithmetic/rounding/min/max/sqrt ops canonicalize any NaN (x != x) to
  ;;   0x7fc00000 before hashing while preserving exact bits for all non-NaN
  ;;   results (including -0.0 vs +0.0, subnormals, and +-Inf).
  ;; ===========================================================================

  (memory 1)

  ;; 64 canonical IEEE-754 f32 bit patterns (little-endian u32 at offset 0..255)
  (data (i32.const 0)
    ;;  0.. 3: +0.0, -0.0, +min_subnormal, -min_subnormal
    "\00\00\00\00\00\00\00\80\01\00\00\00\01\00\00\80"
    ;;  4.. 7: +2*min_sub, -2*min_sub, +3*min_sub, +half_max_sub (0x00400000)
    "\02\00\00\00\02\00\00\80\03\00\00\00\00\00\40\00"
    ;;  8..11: -half_max_sub, +0x00555555, +max_subnormal, -max_subnormal
    "\00\00\40\80\55\55\55\00\ff\ff\7f\00\ff\ff\7f\80"
    ;; 12..15: +min_normal, -min_normal, +min_normal+1ulp, +2^-64
    "\00\00\80\00\00\00\80\80\01\00\80\00\00\00\80\1f"
    ;; 16..19: +2^-63, +0.5-1ulp, +0.5, +0.5+1ulp
    "\00\00\00\20\ff\ff\ff\3e\00\00\00\3f\01\00\00\3f"
    ;; 20..23: -0.5+1ulp, -0.5, -0.5-1ulp, +1.0-1ulp
    "\ff\ff\ff\be\00\00\00\bf\01\00\00\bf\ff\ff\7f\3f"
    ;; 24..27: +1.0, +1.0+1ulp, -1.0+1ulp, -1.0
    "\00\00\80\3f\01\00\80\3f\ff\ff\7f\bf\00\00\80\bf"
    ;; 28..31: -1.0-1ulp, +1.5, -1.5, +2.0
    "\01\00\80\bf\00\00\c0\3f\00\00\c0\bf\00\00\00\40"
    ;; 32..35: -2.0, +2.5, -2.5, +3.5
    "\00\00\00\c0\00\00\20\40\00\00\20\c0\00\00\60\40"
    ;; 36..39: -3.5, +4.5, -4.5, +pi
    "\00\00\60\c0\00\00\90\40\00\00\90\c0\db\0f\49\40"
    ;; 40..43: -pi, +2^22+0.5, +2^22+1.5, -2^22-0.5
    "\db\0f\49\c0\01\00\80\4a\03\00\80\4a\01\00\80\ca"
    ;; 44..47: +2^23-0.5, +2^23, +2^23+1, +2^31-128
    "\ff\ff\ff\4a\00\00\00\4b\01\00\00\4b\ff\ff\ff\4e"
    ;; 48..51: +2^31, -2^31, near sqrt(FLT_MAX), FLT_MAX/2
    "\00\00\00\4f\00\00\00\cf\ff\ff\7f\5f\ff\ff\ff\7e"
    ;; 52..55: +FLT_MAX, -FLT_MAX, +Inf, -Inf
    "\ff\ff\7f\7f\ff\ff\7f\ff\00\00\80\7f\00\00\80\ff"
    ;; 56..59: +qNaN canon, -qNaN canon, +qNaN payload, -qNaN payload
    "\00\00\c0\7f\00\00\c0\ff\34\12\c0\7f\01\ad\de\ff"
    ;; 60..63: +sNaN min, -sNaN min, +sNaN max, -sNaN alternating
    "\01\00\80\7f\01\00\80\ff\ff\ff\bf\7f\a5\a5\a5\ff"
  )

  ;; FNV-1a 64-bit mixing step for a 32-bit value
  (func $mix32 (param $h i64) (param $v i32) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
      (i64.const 0x100000001b3)
    )
  )

  ;; Canonicalize arithmetic NaNs to 0x7fc00000 while keeping exact raw bits
  ;; for every non-NaN value (including -0.0, +0.0, subnormals, +-Inf).
  (func $canon_f32 (param $x f32) (result i32)
    (select
      (i32.const 0x7fc00000)
      (i32.reinterpret_f32 (local.get $x))
      (f32.ne (local.get $x) (local.get $x))
    )
  )

  ;; Probe 1: Bit-exact unary ops & reinterpret round-trips on all 64 vectors
  ;; plus perturbed sNaN/qNaN/subnormal bit patterns.
  (func $probe_bit_exact_unary (param $h i64) (result i64)
    (local $i i32)
    (local $bits i32)
    (local $x f32)
    (local $p i32)

    ;; Sweep the 64 canonical table entries
    (local.set $i (i32.const 0))
    (loop $tbl
      (local.set $bits (i32.load (i32.shl (local.get $i) (i32.const 2))))
      (local.set $x (f32.reinterpret_i32 (local.get $bits)))

      ;; Store as f32 to scratch slot 0x400 and reload to verify bit-exact memory round-trip
      (f32.store (i32.const 0x400) (local.get $x))
      (local.set $h (call $mix32 (local.get $h) (i32.load (i32.const 0x400))))

      ;; Bit-exact abs and neg (must preserve exact NaN payload bits!)
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.abs (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.neg (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.neg (f32.abs (local.get $x))))))

      ;; Unary rounding & sqrt (canonicalized only if NaN)
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.ceil (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.floor (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.trunc (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.nearest (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sqrt (local.get $x)))))

      ;; Safe trunc to i32_s / i32_u when in exact Wasm non-trapping range
      (if (i32.and
            (f32.ge (local.get $x) (f32.const -2147483648.0))
            (f32.lt (local.get $x) (f32.const 2147483648.0)))
        (then
          (local.set $h (call $mix32 (local.get $h) (i32.trunc_f32_s (local.get $x))))
        )
      )
      (if (i32.and
            (f32.gt (local.get $x) (f32.const -1.0))
            (f32.lt (local.get $x) (f32.const 4294967296.0)))
        (then
          (local.set $h (call $mix32 (local.get $h) (i32.trunc_f32_u (local.get $x))))
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $tbl (i32.lt_u (local.get $i) (i32.const 64)))
    )

    ;; Sweep 512 procedurally generated sNaN/qNaN payloads through abs/neg/copysign
    (local.set $p (i32.const 0x13579bdf))
    (local.set $i (i32.const 0))
    (loop $nan_loop
      (local.set $p
        (i32.add (i32.mul (local.get $p) (i32.const 1664525)) (i32.const 1013904223)))
      ;; Construct an arbitrary NaN (exponent = 0xff, non-zero mantissa)
      (local.set $bits
        (i32.or (i32.or (local.get $p) (i32.const 0x7f800000)) (i32.const 1)))
      (local.set $x (f32.reinterpret_i32 (local.get $bits)))

      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.abs (local.get $x)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.neg (local.get $x)))))
      (local.set $h
        (call $mix32
          (local.get $h)
          (i32.reinterpret_f32
            (f32.copysign (local.get $x) (f32.reinterpret_i32 (i32.xor (local.get $bits) (i32.const 0x80000000)))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $nan_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $h)
  )

  ;; Probe 2: All-pairs 64x64 binary matrix (copysign, min, max, add, sub, mul, div, 6 cmps)
  (func $probe_binary_matrix (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $a f32)
    (local $b f32)
    (local $cmp i32)

    (local.set $i (i32.const 0))
    (loop $outer
      (local.set $a (f32.load (i32.shl (local.get $i) (i32.const 2))))
      (local.set $j (i32.const 0))
      (loop $inner
        (local.set $b (f32.load (i32.shl (local.get $j) (i32.const 2))))

        ;; copysign is bit-exact even for arbitrary NaN payloads
        (local.set $h
          (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.copysign (local.get $a) (local.get $b)))))

        ;; min / max (tests -0.0/+0.0 ordering and NaN propagation)
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.min (local.get $a) (local.get $b)))))
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.max (local.get $a) (local.get $b)))))

        ;; Four IEEE-754 arithmetic ops
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.add (local.get $a) (local.get $b)))))
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sub (local.get $a) (local.get $b)))))
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.mul (local.get $a) (local.get $b)))))
        (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.div (local.get $a) (local.get $b)))))

        ;; Pack all 6 IEEE-754 comparisons into a 6-bit mask
        (local.set $cmp
          (i32.or
            (i32.or
              (f32.eq (local.get $a) (local.get $b))
              (i32.shl (f32.ne (local.get $a) (local.get $b)) (i32.const 1)))
            (i32.or
              (i32.or
                (i32.shl (f32.lt (local.get $a) (local.get $b)) (i32.const 2))
                (i32.shl (f32.gt (local.get $a) (local.get $b)) (i32.const 3)))
              (i32.or
                (i32.shl (f32.le (local.get $a) (local.get $b)) (i32.const 4))
                (i32.shl (f32.ge (local.get $a) (local.get $b)) (i32.const 5))))))
        (local.set $h (call $mix32 (local.get $h) (local.get $cmp)))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $inner (i32.lt_u (local.get $j) (i32.const 64)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $outer (i32.lt_u (local.get $i) (i32.const 64)))
    )

    (local.get $h)
  )

  ;; Probe 3: Ties-to-even rounding sweep across [-64.5, +64.5] + +-1 ULP neighbors
  (func $probe_ties_to_even (param $h i64) (result i64)
    (local $k i32)
    (local $v f32)
    (local $bits i32)
    (local $u f32)

    ;; k in [-258, +258] -> v = k * 0.25 (covers every .0, .25, .5, .75)
    (local.set $k (i32.const -258))
    (loop $tie_loop
      (local.set $v (f32.mul (f32.convert_i32_s (local.get $k)) (f32.const 0.25)))
      (local.set $bits (i32.reinterpret_f32 (local.get $v)))

      ;; Exact value
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.nearest (local.get $v)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.ceil (local.get $v)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.floor (local.get $v)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.trunc (local.get $v)))))

      ;; +1 ULP neighbor (when non-zero)
      (if (i32.ne (i32.and (local.get $bits) (i32.const 0x7fffffff)) (i32.const 0))
        (then
          (local.set $u (f32.reinterpret_i32 (i32.add (local.get $bits) (i32.const 1))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.nearest (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.ceil (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.floor (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.trunc (local.get $u)))))

          ;; -1 ULP neighbor
          (local.set $u (f32.reinterpret_i32 (i32.sub (local.get $bits) (i32.const 1))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.nearest (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.ceil (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.floor (local.get $u)))))
          (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.trunc (local.get $u)))))
        )
      )

      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $tie_loop (i32.le_s (local.get $k) (i32.const 258)))
    )

    (local.get $h)
  )

  ;; Probe 4: Subnormal gradual-underflow ladder (2^0 -> 2^-149 -> 0) & recovery
  (func $probe_subnormal_ladder (param $h i64) (result i64)
    (local $step i32)
    (local $pos f32)
    (local $neg f32)
    (local $sub f32)
    (local $m i32)

    ;; Walk both +1.0 and -1.0 down by halving 155 times through all 23 subnormal bits into +-0.0
    (local.set $pos (f32.const 1.0))
    (local.set $neg (f32.const -1.0))
    (local.set $step (i32.const 0))
    (loop $descent
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (local.get $pos))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (local.get $neg))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sqrt (local.get $pos)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.ceil (local.get $pos)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.floor (local.get $neg)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.nearest (local.get $neg)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.add (local.get $pos) (local.get $neg)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sub (local.get $neg) (local.get $pos)))))

      ;; Test gradual underflow subtraction near normal/subnormal cliff
      (local.set $sub (f32.mul (local.get $pos) (f32.const 1.5)))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sub (local.get $sub) (local.get $pos)))))

      (local.set $pos (f32.mul (local.get $pos) (f32.const 0.5)))
      (local.set $neg (f32.mul (local.get $neg) (f32.const 0.5)))

      (local.set $step (i32.add (local.get $step) (i32.const 1)))
      (br_if $descent (i32.lt_u (local.get $step) (i32.const 155)))
    )

    ;; Sweep strided raw subnormal mantissas 1..0x007fffff (stride 4093)
    (local.set $m (i32.const 1))
    (loop $sub_mant
      (local.set $pos (f32.reinterpret_i32 (local.get $m)))
      (local.set $neg (f32.reinterpret_i32 (i32.or (local.get $m) (i32.const 0x80000000))))

      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.sqrt (local.get $pos)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.mul (local.get $pos) (f32.const 2.0)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.mul (local.get $pos) (f32.const 0.5)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.div (local.get $pos) (f32.const 3.0)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.min (local.get $pos) (local.get $neg)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.max (local.get $pos) (local.get $neg)))))

      (local.set $m (i32.add (local.get $m) (i32.const 4093)))
      (br_if $sub_mant (i32.le_u (local.get $m) (i32.const 0x007fffff)))
    )

    (local.get $h)
  )

  ;; Probe 5: Integer -> f32 and f64 -> f32 double-rounding & ties-to-even boundaries
  (func $probe_conversions (param $h i64) (result i64)
    (local $i i32)
    (local $v32 i32)
    (local $v64 i64)
    (local $d f64)

    ;; Sweep 512 integers around 2^24 (where f32 ULP becomes 2 and ties-to-even kicks in)
    (local.set $i (i32.const 0))
    (loop $conv32
      (local.set $v32 (i32.add (i32.const 0x00ffff00) (local.get $i)))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.convert_i32_s (local.get $v32)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.convert_i32_u (local.get $v32)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.convert_i32_s (i32.sub (i32.const 0) (local.get $v32))))))

      ;; 64-bit tie points around 2^53 and 2^63-1
      (local.set $v64 (i64.add (i64.const 0x0020000000000000) (i64.extend_i32_u (local.get $i))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.convert_i64_s (local.get $v64)))))
      (local.set $h (call $mix32 (local.get $h) (i32.reinterpret_f32 (f32.convert_i64_u (local.get $v64)))))

      ;; Demotion from f64 around f32 subnormal threshold (2^-149 = 1.401298464324817e-45)
      (local.set $d (f64.mul (f64.convert_i32_u (local.get $i)) (f64.const 7.006492321624085e-46)))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.demote_f64 (local.get $d)))))
      (local.set $h (call $mix32 (local.get $h) (call $canon_f32 (f32.demote_f64 (f64.neg (local.get $d))))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $conv32 (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $h)
  )

  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $round i32)

    ;; FNV-1a 64-bit offset basis
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Execute 3 full verification sweeps
    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $h (call $probe_bit_exact_unary (local.get $h)))
      (local.set $h (call $probe_binary_matrix (local.get $h)))
      (local.set $h (call $probe_ties_to_even (local.get $h)))
      (local.set $h (call $probe_subnormal_ladder (local.get $h)))
      (local.set $h (call $probe_conversions (local.get $h)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 3)))
    )

    (local.get $h)
  )
)

(module
  ;; ===========================================================================
  ;; simd-pmin-pmax-nan-kernel (Wasm 2.0 SIMD128)
  ;;
  ;; Handcrafted Wasm 2.0 floating-point vector suite contrasting:
  ;;   - IEEE NaN-propagating `f32x4.min`/`max` & `f64x2.min`/`max`
  ;;     (which propagate NaN from either operand and order -0.0 < +0.0)
  ;;   - Pseudo lane-preserving `f32x4.pmin`/`pmax` & `f64x2.pmin`/`pmax`
  ;;     (defined as `b < a ? b : a` and `a < b ? b : a`, preserving exact
  ;;     first-operand bits on NaN or signed-zero ties)
  ;;
  ;; NaN determinism note:
  ;;   Per Wasm 2.0 spec, arithmetic `f32x4.min`/`max` and `f64x2.min`/`max`
  ;;   may yield any canonical/arithmetic NaN bit pattern when either input is
  ;;   NaN, so NaN lanes of `min`/`max` are canonicalized via vectorized
  ;;   `v128.bitselect` before hashing while preserving exact raw bits for all
  ;;   non-NaN results (including -0.0 vs +0.0, subnormals, +-Inf).
  ;;   Conversely, `pmin`/`pmax` select one input lane unmodified (tested with
  ;;   quiet NaNs and signed zeros), so their raw 128-bit lane patterns are
  ;;   hashed directly to verify lane-preserving semantics and operand-order
  ;;   sensitivity.
  ;; ===========================================================================

  (memory 1)

  ;; ---------------------------------------------------------------------------
  ;; Static SIMD corner-case tables:
  ;;   0x0000..0x007F : 8 x f32x4 vectors (32 f32 corner values)
  ;;   0x0100..0x017F : 8 x f64x2 vectors (16 f64 corner values)
  ;;   0x0200..0x09FF : Scratch stream buffers (re-initialized each call)
  ;; ---------------------------------------------------------------------------
  (data (i32.const 0)
    ;; Vec 0: +0.0, -0.0, +qNaN_canon, -qNaN_canon
    "\00\00\00\00\00\00\00\80\00\00\c0\7f\00\00\c0\ff"
    ;; Vec 1: -0.0, +0.0, +qNaN_0x1234, -qNaN_0x5678
    "\00\00\00\80\00\00\00\00\34\12\c0\7f\78\56\c0\ff"
    ;; Vec 2: +min_sub, -min_sub, +max_sub, -max_sub
    "\01\00\00\00\01\00\00\80\ff\ff\7f\00\ff\ff\7f\80"
    ;; Vec 3: +min_norm, -min_norm, +1.0, -1.0
    "\00\00\80\00\00\00\80\80\00\00\80\3f\00\00\80\bf"
    ;; Vec 4: +0.5, -0.5, +pi, -pi
    "\00\00\00\3f\00\00\00\bf\db\0f\49\40\db\0f\49\c0"
    ;; Vec 5: +FLT_MAX, -FLT_MAX, +Inf, -Inf
    "\ff\ff\7f\7f\ff\ff\7f\ff\00\00\80\7f\00\00\80\ff"
    ;; Vec 6: +qNaN_0x2a5a, -0.0, +0.0, -qNaN_0x3f01
    "\5a\2a\c0\7f\00\00\00\80\00\00\00\00\01\3f\c0\ff"
    ;; Vec 7: -2.5, +qNaN_0x00ff, -qNaN_0x0f0f, +2.5
    "\00\00\20\c0\ff\00\c0\7f\0f\0f\c0\ff\00\00\20\40"
  )

  (data (i32.const 256)
    ;; Vec 0: +0.0, -0.0
    "\00\00\00\00\00\00\00\00\00\00\00\00\00\00\00\80"
    ;; Vec 1: -0.0, +0.0
    "\00\00\00\00\00\00\00\80\00\00\00\00\00\00\00\00"
    ;; Vec 2: +qNaN64_canon, -qNaN64_canon
    "\00\00\00\00\00\00\f8\7f\00\00\00\00\00\00\f8\ff"
    ;; Vec 3: +qNaN64_0x123456789abc, -qNaN64_0xdeadbeef0123
    "\bc\9a\78\56\34\12\f8\7f\23\01\ef\be\ad\de\f8\ff"
    ;; Vec 4: +min_sub64, -min_sub64
    "\01\00\00\00\00\00\00\00\01\00\00\00\00\00\00\80"
    ;; Vec 5: +1.0, -1.0
    "\00\00\00\00\00\00\f0\3f\00\00\00\00\00\00\f0\bf"
    ;; Vec 6: +DBL_MAX, -DBL_MAX
    "\ff\ff\ff\ff\ff\ff\ef\7f\ff\ff\ff\ff\ff\ff\ef\ff"
    ;; Vec 7: +Inf, -Inf
    "\00\00\00\00\00\00\f0\7f\00\00\00\00\00\00\f0\ff"
  )

  ;; ---------------------------------------------------------------------------
  ;; FNV-1a 64-bit mixing helpers
  ;; ---------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 0x100000001b3)
    )
  )

  (func $mix_v128 (param $h i64) (param $v v128) (result i64)
    (local.set $h (call $mix64 (local.get $h) (i64x2.extract_lane 0 (local.get $v))))
    (call $mix64 (local.get $h) (i64x2.extract_lane 1 (local.get $v)))
  )

  ;; Vectorized NaN canonicalization for f32x4 arithmetic outputs:
  ;; replaces any NaN lane (v != v) with canonical +qNaN (0x7fc00000),
  ;; keeping exact bits for all non-NaN lanes (-0.0, +0.0, subnormals, +-Inf).
  (func $canon_f32x4 (param $v v128) (result v128)
    (v128.bitselect
      (v128.const i32x4 0x7fc00000 0x7fc00000 0x7fc00000 0x7fc00000)
      (local.get $v)
      (f32x4.ne (local.get $v) (local.get $v))
    )
  )

  ;; Vectorized NaN canonicalization for f64x2 arithmetic outputs:
  ;; replaces any NaN lane (v != v) with canonical +qNaN (0x7ff8000000000000).
  (func $canon_f64x2 (param $v v128) (result v128)
    (v128.bitselect
      (v128.const i64x2 0x7ff8000000000000 0x7ff8000000000000)
      (local.get $v)
      (f64x2.ne (local.get $v) (local.get $v))
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 1: Exhaustive f32x4 all-pairs matrix across 4 lane rotations
  ;; Contrasts f32x4.min vs f32x4.pmin and f32x4.max vs f32x4.pmax for every
  ;; signed-zero, subnormal, infinity, and quiet-NaN lane pairing.
  ;; ---------------------------------------------------------------------------
  (func $probe_f32x4_matrix (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $rot i32)
    (local $a v128)
    (local $b v128)
    (local $vmin v128)
    (local $vmax v128)
    (local $vpmin v128)
    (local $vpmax v128)
    (local $div_mask i32)

    (local.set $i (i32.const 0))
    (loop $outer
      (local.set $a (v128.load (i32.shl (local.get $i) (i32.const 4))))
      (local.set $j (i32.const 0))
      (loop $inner
        (local.set $b (v128.load (i32.shl (local.get $j) (i32.const 4))))

        ;; Rotate lanes of $b through all 4 positions so every lane of $a
        ;; meets every lane of $b (32 x 32 = 1024 exact lane pairs).
        (local.set $rot (i32.const 0))
        (loop $rots
          (local.set $vmin (call $canon_f32x4 (f32x4.min (local.get $a) (local.get $b))))
          (local.set $vmax (call $canon_f32x4 (f32x4.max (local.get $a) (local.get $b))))
          (local.set $vpmin (f32x4.pmin (local.get $a) (local.get $b)))
          (local.set $vpmax (f32x4.pmax (local.get $a) (local.get $b)))

          ;; Hash canonicalized IEEE min/max and bit-exact lane-preserving pmin/pmax
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vmax)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmax)))

          ;; Compute 8-bit divergence signature between min/pmin and max/pmax:
          ;;   bits 0..3: lanes where raw bit pattern of min != pmin (catches -0/+0 & NaN!)
          ;;   bits 4..7: lanes where raw bit pattern of max != pmax
          (local.set $div_mask
            (i32.or
              (i32x4.bitmask (i32x4.ne (local.get $vmin) (call $canon_f32x4 (local.get $vpmin))))
              (i32.shl
                (i32x4.bitmask (i32x4.ne (local.get $vmax) (call $canon_f32x4 (local.get $vpmax))))
                (i32.const 4))))
          (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $div_mask))))

          ;; Also test reversed operand order (b, a) to verify commutativity of min/max
          ;; vs non-commutativity of pmin/pmax on (-0.0, +0.0) and (finite, qNaN)
          (local.set $vpmin (f32x4.pmin (local.get $b) (local.get $a)))
          (local.set $vpmax (f32x4.pmax (local.get $b) (local.get $a)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmax)))

          ;; Rotate $b left by 1 f32 lane
          (local.set $b
            (i8x16.shuffle 4 5 6 7 8 9 10 11 12 13 14 15 0 1 2 3
              (local.get $b) (local.get $b)))

          (local.set $rot (i32.add (local.get $rot) (i32.const 1)))
          (br_if $rots (i32.lt_u (local.get $rot) (i32.const 4)))
        )

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $inner (i32.lt_u (local.get $j) (i32.const 8)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $outer (i32.lt_u (local.get $i) (i32.const 8)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 2: Exhaustive f64x2 all-pairs matrix across both lane swaps
  ;; Contrasts f64x2.min vs f64x2.pmin and f64x2.max vs f64x2.pmax.
  ;; ---------------------------------------------------------------------------
  (func $probe_f64x2_matrix (param $h i64) (result i64)
    (local $i i32)
    (local $j i32)
    (local $rot i32)
    (local $a v128)
    (local $b v128)
    (local $vmin v128)
    (local $vmax v128)
    (local $vpmin v128)
    (local $vpmax v128)
    (local $div_mask i32)

    (local.set $i (i32.const 0))
    (loop $outer
      (local.set $a (v128.load offset=256 (i32.shl (local.get $i) (i32.const 4))))
      (local.set $j (i32.const 0))
      (loop $inner
        (local.set $b (v128.load offset=256 (i32.shl (local.get $j) (i32.const 4))))

        (local.set $rot (i32.const 0))
        (loop $rots
          (local.set $vmin (call $canon_f64x2 (f64x2.min (local.get $a) (local.get $b))))
          (local.set $vmax (call $canon_f64x2 (f64x2.max (local.get $a) (local.get $b))))
          (local.set $vpmin (f64x2.pmin (local.get $a) (local.get $b)))
          (local.set $vpmax (f64x2.pmax (local.get $a) (local.get $b)))

          (local.set $h (call $mix_v128 (local.get $h) (local.get $vmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vmax)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmax)))

          ;; 4-bit divergence signature (f64x2 lane bitmasks)
          (local.set $div_mask
            (i32.or
              (i64x2.bitmask (i64x2.ne (local.get $vmin) (call $canon_f64x2 (local.get $vpmin))))
              (i32.shl
                (i64x2.bitmask (i64x2.ne (local.get $vmax) (call $canon_f64x2 (local.get $vpmax))))
                (i32.const 2))))
          (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $div_mask))))

          ;; Reversed operand order
          (local.set $vpmin (f64x2.pmin (local.get $b) (local.get $a)))
          (local.set $vpmax (f64x2.pmax (local.get $b) (local.get $a)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmin)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $vpmax)))

          ;; Swap the two f64 lanes of $b
          (local.set $b
            (i8x16.shuffle 8 9 10 11 12 13 14 15 0 1 2 3 4 5 6 7
              (local.get $b) (local.get $b)))

          (local.set $rot (i32.add (local.get $rot) (i32.const 1)))
          (br_if $rots (i32.lt_u (local.get $rot) (i32.const 2)))
        )

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $inner (i32.lt_u (local.get $j) (i32.const 8)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $outer (i32.lt_u (local.get $i) (i32.const 8)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Probe 3: Signal-clamping & signed-zero tournament pipeline
  ;; Synthesizes a 128-vector stream with injected -0.0, +0.0, +-Inf, and
  ;; distinct quiet NaNs, then compares:
  ;;   (a) IEEE NaN-propagating clamp: min(max(x, lo), hi)
  ;;   (b) NaN-sanitizing clamp via pmin/pmax: pmin(hi, pmax(lo, x))
  ;;   (c) NaN-preserving clamp via pmin/pmax: pmin(pmax(x, lo), hi)
  ;; plus a signed-zero polarity sweep across f32x4 and f64x2.
  ;; ---------------------------------------------------------------------------
  (func $probe_clamp_and_zero_tournament (param $h i64) (result i64)
    (local $i i32)
    (local $seed i32)
    (local $x32 v128)
    (local $lo32 v128)
    (local $hi32 v128)
    (local $x64 v128)
    (local $lo64 v128)
    (local $hi64 v128)
    (local $ieee_c v128)
    (local $san_c v128)
    (local $pres_c v128)
    (local $acc_min32 v128)
    (local $acc_pmin32 v128)
    (local $acc_max32 v128)
    (local $acc_pmax32 v128)
    (local $acc_min64 v128)
    (local $acc_pmin64 v128)
    (local $acc_max64 v128)
    (local $acc_pmax64 v128)

    ;; Bounds include -0.0 and +0.0 in alternating lanes to stress tie behavior
    (local.set $lo32 (v128.const f32x4 -1.0 -0.0 -0.5 0.0))
    (local.set $hi32 (v128.const f32x4  1.0  0.0  0.5 2.0))
    (local.set $lo64 (v128.const f64x2 -0.0 -1.5))
    (local.set $hi64 (v128.const f64x2  0.0  1.5))

    ;; Running reduction accumulators (seeded with finite sentinels)
    (local.set $acc_min32  (v128.const f32x4  100.0  0.0 -0.0  100.0))
    (local.set $acc_pmin32 (v128.const f32x4  100.0  0.0 -0.0  100.0))
    (local.set $acc_max32  (v128.const f32x4 -100.0 -0.0  0.0 -100.0))
    (local.set $acc_pmax32 (v128.const f32x4 -100.0 -0.0  0.0 -100.0))
    (local.set $acc_min64  (v128.const f64x2  100.0 -0.0))
    (local.set $acc_pmin64 (v128.const f64x2  100.0 -0.0))
    (local.set $acc_max64  (v128.const f64x2 -100.0  0.0))
    (local.set $acc_pmax64 (v128.const f64x2 -100.0  0.0))

    (local.set $seed (i32.const 0x9e3779b9))
    (local.set $i (i32.const 0))
    (loop $stream
      ;; Advance deterministic LCG
      (local.set $seed
        (i32.add (i32.mul (local.get $seed) (i32.const 1664525)) (i32.const 1013904223)))

      ;; Pull base corner vector from table and perturb finite lanes deterministically
      (local.set $x32 (v128.load (i32.shl (i32.and (local.get $i) (i32.const 7)) (i32.const 4))))
      (if (i32.and (local.get $i) (i32.const 1))
        (then
          (local.set $x32 (f32x4.neg (local.get $x32)))
        )
      )
      (if (i32.eq (i32.and (local.get $i) (i32.const 3)) (i32.const 2))
        (then
          ;; Blend a deterministic scaled finite vector with the corner vector
          (local.set $x32
            (v128.bitselect
              (f32x4.mul
                (f32x4.convert_i32x4_s
                  (i32x4.sub
                    (i32x4.splat (i32.and (local.get $seed) (i32.const 15)))
                    (v128.const i32x4 8 7 6 5)))
                (v128.const f32x4 0.25 -0.25 0.5 -0.5))
              (local.get $x32)
              (v128.const i32x4 0xffffffff 0 0xffffffff 0)))
        )
      )

      ;; Three f32x4 clamp modes
      (local.set $ieee_c
        (call $canon_f32x4
          (f32x4.min (f32x4.max (local.get $x32) (local.get $lo32)) (local.get $hi32))))
      (local.set $san_c
        (f32x4.pmin (local.get $hi32) (f32x4.pmax (local.get $lo32) (local.get $x32))))
      (local.set $pres_c
        (f32x4.pmin (f32x4.pmax (local.get $x32) (local.get $lo32)) (local.get $hi32)))

      (local.set $h (call $mix_v128 (local.get $h) (local.get $ieee_c)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $san_c)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $pres_c)))

      ;; Update f32x4 reductions:
      ;;   - min/max will poison any lane that ever sees a NaN
      ;;   - pmin(acc, x) / pmax(acc, x) ignore NaN inputs and keep finite extrema!
      (local.set $acc_min32 (call $canon_f32x4 (f32x4.min (local.get $acc_min32) (local.get $x32))))
      (local.set $acc_pmin32 (f32x4.pmin (local.get $acc_pmin32) (local.get $x32)))
      (local.set $acc_max32 (call $canon_f32x4 (f32x4.max (local.get $acc_max32) (local.get $x32))))
      (local.set $acc_pmax32 (f32x4.pmax (local.get $acc_pmax32) (local.get $x32)))

      ;; Parallel f64x2 stream
      (local.set $x64 (v128.load offset=256 (i32.shl (i32.and (local.get $i) (i32.const 7)) (i32.const 4))))
      (if (i32.and (local.get $i) (i32.const 2))
        (then
          (local.set $x64 (f64x2.neg (local.get $x64)))
        )
      )

      (local.set $ieee_c
        (call $canon_f64x2
          (f64x2.min (f64x2.max (local.get $x64) (local.get $lo64)) (local.get $hi64))))
      (local.set $san_c
        (f64x2.pmin (local.get $hi64) (f64x2.pmax (local.get $lo64) (local.get $x64))))
      (local.set $pres_c
        (f64x2.pmin (f64x2.pmax (local.get $x64) (local.get $lo64)) (local.get $hi64)))

      (local.set $h (call $mix_v128 (local.get $h) (local.get $ieee_c)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $san_c)))
      (local.set $h (call $mix_v128 (local.get $h) (local.get $pres_c)))

      (local.set $acc_min64 (call $canon_f64x2 (f64x2.min (local.get $acc_min64) (local.get $x64))))
      (local.set $acc_pmin64 (f64x2.pmin (local.get $acc_pmin64) (local.get $x64)))
      (local.set $acc_max64 (call $canon_f64x2 (f64x2.max (local.get $acc_max64) (local.get $x64))))
      (local.set $acc_pmax64 (f64x2.pmax (local.get $acc_pmax64) (local.get $x64)))

      ;; Periodically reset poisoned IEEE accumulators so subsequent windows test fresh transitions
      (if (i32.eq (i32.and (local.get $i) (i32.const 15)) (i32.const 15))
        (then
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_min32)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_pmin32)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_max32)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_pmax32)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_min64)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_pmin64)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_max64)))
          (local.set $h (call $mix_v128 (local.get $h) (local.get $acc_pmax64)))
          (local.set $acc_min32  (v128.const f32x4  100.0 -0.0  0.0  100.0))
          (local.set $acc_pmin32 (v128.const f32x4  100.0 -0.0  0.0  100.0))
          (local.set $acc_max32  (v128.const f32x4 -100.0  0.0 -0.0 -100.0))
          (local.set $acc_pmax32 (v128.const f32x4 -100.0  0.0 -0.0 -100.0))
          (local.set $acc_min64  (v128.const f64x2  100.0  0.0))
          (local.set $acc_pmin64 (v128.const f64x2  100.0  0.0))
          (local.set $acc_max64  (v128.const f64x2 -100.0 -0.0))
          (local.set $acc_pmax64 (v128.const f64x2 -100.0 -0.0))
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $stream (i32.lt_u (local.get $i) (i32.const 128)))
    )

    (local.get $h)
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported pure, idempotent entry point returning 64-bit FNV-1a checksum
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $round i32)

    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $h (call $probe_f32x4_matrix (local.get $h)))
      (local.set $h (call $probe_f64x2_matrix (local.get $h)))
      (local.set $h (call $probe_clamp_and_zero_tournament (local.get $h)))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 8)))
    )

    (local.get $h)
  )
)

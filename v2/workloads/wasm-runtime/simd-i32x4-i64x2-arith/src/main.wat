(module
  ;; ============================================================================
  ;; 32-bit/64-bit SIMD128 ARX Stream Mixer & Widening PolyMAC Engine (Wasm 2.0)
  ;; Exercises EVERY non-float i32x4 and i64x2 instruction in Wasm 2.0:
  ;;   i32x4: splat, extract_lane, replace_lane,
  ;;          eq, ne, lt_s, lt_u, gt_s, gt_u, le_s, le_u, ge_s, ge_u,
  ;;          abs, neg, all_true, bitmask,
  ;;          extend_low_i16x8_s/u, extend_high_i16x8_s/u,
  ;;          shl, shr_s, shr_u, add, sub, mul,
  ;;          min_s, min_u, max_s, max_u, dot_i16x8_s,
  ;;          extmul_low_i16x8_s/u, extmul_high_i16x8_s/u,
  ;;          extadd_pairwise_i16x8_s, extadd_pairwise_i16x8_u
  ;;   i64x2: splat, extract_lane, replace_lane,
  ;;          eq, ne, lt_s, gt_s, le_s, ge_s,
  ;;          abs, neg, all_true, bitmask,
  ;;          extend_low_i32x4_s/u, extend_high_i32x4_s/u,
  ;;          shl, shr_s, shr_u, add, sub, mul,
  ;;          extmul_low_i32x4_s/u, extmul_high_i32x4_s/u
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  ;; 1 page (64 KiB) linear memory:
  ;;   0x0000..0x2000 : 512 packed 16-bit telemetry blocks (8192 B)
  ;;   0x2000..0x4000 : 512 i32x4 ARX & range-filtered state blocks (8192 B)
  ;;   0x4000..0x6000 : 512 i64x2 widening PolyMAC state blocks (8192 B)
  ;;   0x6000..0x8000 : 512 i32x4 round whitening keys (8192 B)
  (memory $mem 1)

  ;; ----------------------------------------------------------------------------
  ;; FNV-1a 32-bit hash mixer
  ;; ----------------------------------------------------------------------------
  (func $fnv1a (param $h i32) (param $v i32) (result i32)
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (local.get $v) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 8)) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 16)) (i32.const 255))) (i32.const 16777619)))
    (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 24)) (i32.const 255))) (i32.const 16777619))
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministically initialize all 4 state buffers (32 KiB)
  ;; ----------------------------------------------------------------------------
  (func $init_state
    (local $i i32)
    (local $off i32)
    (local $rng i32)
    (local $v32 v128)
    (local $k32 v128)
    (local $v64 v128)

    (local.set $rng (i32.const 0x9E3779B9))
    (local.set $i (i32.const 0))
    (loop $init_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))

      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $v32
        (i32x4.add
          (i32x4.splat (local.get $rng))
          (i32x4.mul
            (i32x4.splat (local.get $i))
            (v128.const i32x4 2654435761 2246822519 3266489917 668265263)
          )
        )
      )
      (local.set $k32
        (v128.xor
          (i32x4.splat (i32.rotl (local.get $rng) (i32.const 11)))
          (v128.const i32x4 0x85EBCA6B 0xC2B2AE35 0x27D4EB2F 0x165667B1)
        )
      )
      (local.set $v64
        (i64x2.add
          (i64x2.splat (i64.extend_i32_s (local.get $rng)))
          (v128.const i64x2 0x736F6D6570736575 0x646F72616E646F6D)
        )
      )

      (v128.store (local.get $off) (local.get $v32))
      (v128.store (i32.add (i32.const 0x2000) (local.get $off)) (v128.xor (local.get $v32) (local.get $k32)))
      (v128.store (i32.add (i32.const 0x4000) (local.get $off)) (local.get $v64))
      (v128.store (i32.add (i32.const 0x6000) (local.get $off)) (local.get $k32))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 1: i32x4 Widening, ARX Transform, Clamping & All-10 Comparison Engine
  ;; ----------------------------------------------------------------------------
  (func $stage_i32x4 (param $round i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $raw v128)
    (local $st v128)
    (local $key v128)
    (local $w_ext v128)
    (local $w_mul v128)
    (local $w_pw v128)
    (local $a v128)
    (local $b v128)
    (local $clamped v128)
    (local $m0 v128)
    (local $m1 v128)
    (local $m2 v128)
    (local $m3 v128)
    (local $m4 v128)
    (local $m5 v128)
    (local $m6 v128)
    (local $m7 v128)
    (local $m8 v128)
    (local $m9 v128)
    (local $lane0 i32)
    (local $acc i32)

    (local.set $acc (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $i32_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))
      (local.set $raw (v128.load (local.get $off)))
      (local.set $st (v128.load (i32.add (i32.const 0x2000) (local.get $off))))
      (local.set $key (v128.load (i32.add (i32.const 0x6000) (local.get $off))))

      ;; All 4 i32x4.extend_*_i16x8_* instructions
      (local.set $w_ext
        (i32x4.add
          (i32x4.sub (i32x4.extend_low_i16x8_s (local.get $raw)) (i32x4.extend_high_i16x8_s (local.get $raw)))
          (i32x4.add (i32x4.extend_low_i16x8_u (local.get $key)) (i32x4.extend_high_i16x8_u (local.get $key)))
        )
      )

      ;; All 4 i32x4.extmul_*_i16x8_* instructions
      (local.set $w_mul
        (v128.xor
          (i32x4.add (i32x4.extmul_low_i16x8_s (local.get $raw) (local.get $key)) (i32x4.extmul_high_i16x8_s (local.get $raw) (local.get $key)))
          (i32x4.sub (i32x4.extmul_low_i16x8_u (local.get $raw) (local.get $st)) (i32x4.extmul_high_i16x8_u (local.get $raw) (local.get $st)))
        )
      )

      ;; Both extadd_pairwise_i16x8_* + dot_i16x8_s
      (local.set $w_pw
        (i32x4.add
          (i32x4.dot_i16x8_s (local.get $raw) (local.get $key))
          (i32x4.sub (i32x4.extadd_pairwise_i16x8_s (local.get $raw)) (i32x4.extadd_pairwise_i16x8_u (local.get $st)))
        )
      )

      ;; ARX mixing: add, sub, mul, shl, shr_s, shr_u, abs, neg
      (local.set $a (i32x4.add (local.get $st) (i32x4.mul (local.get $w_ext) (v128.const i32x4 0x9E3779B1 0x85EBCA77 0xC2B2AE3D 0x27D4EB2F))))
      (local.set $a (v128.xor (i32x4.shl (local.get $a) (i32.const 7)) (i32x4.shr_u (local.get $a) (i32.const 25))))
      (local.set $b (i32x4.sub (i32x4.abs (local.get $w_mul)) (i32x4.shr_s (local.get $w_pw) (i32.const 3))))
      (local.set $b (i32x4.add (i32x4.neg (local.get $b)) (i32x4.splat (local.get $round))))

      ;; Signed & unsigned min/max clamping
      (local.set $clamped
        (v128.xor
          (i32x4.max_s (i32x4.min_s (local.get $a) (local.get $b)) (local.get $w_ext))
          (i32x4.min_u (i32x4.max_u (local.get $a) (local.get $key)) (local.get $w_mul))
        )
      )

      ;; Exercise extract_lane & replace_lane for cross-lane diffusion
      (local.set $lane0
        (i32.xor
          (i32.add (i32x4.extract_lane 0 (local.get $clamped)) (i32x4.extract_lane 1 (local.get $clamped)))
          (i32.add (i32x4.extract_lane 2 (local.get $clamped)) (i32x4.extract_lane 3 (local.get $clamped)))
        )
      )
      (local.set $clamped (i32x4.replace_lane 0 (local.get $clamped) (i32.rotl (local.get $lane0) (i32.const 5))))

      ;; Exercise ALL 10 i32x4 comparison instructions
      (local.set $m0 (i32x4.eq (local.get $a) (local.get $b)))
      (local.set $m1 (i32x4.ne (local.get $clamped) (local.get $st)))
      (local.set $m2 (i32x4.lt_s (local.get $a) (local.get $b)))
      (local.set $m3 (i32x4.lt_u (local.get $a) (local.get $key)))
      (local.set $m4 (i32x4.gt_s (local.get $b) (local.get $w_ext)))
      (local.set $m5 (i32x4.gt_u (local.get $clamped) (local.get $w_pw)))
      (local.set $m6 (i32x4.le_s (local.get $w_ext) (local.get $w_mul)))
      (local.set $m7 (i32x4.le_u (local.get $st) (local.get $a)))
      (local.set $m8 (i32x4.ge_s (local.get $clamped) (local.get $a)))
      (local.set $m9 (i32x4.ge_u (local.get $b) (local.get $key)))

      ;; Branchless mask blending via v128.bitselect + v128.andnot + v128.not
      (local.set $clamped
        (v128.bitselect
          (local.get $clamped)
          (v128.xor (local.get $a) (v128.not (local.get $b)))
          (v128.or (v128.and (local.get $m2) (local.get $m5)) (v128.andnot (local.get $m8) (local.get $m0)))
        )
      )

      (v128.store (i32.add (i32.const 0x2000) (local.get $off)) (local.get $clamped))

      ;; Exercise i32x4.all_true, i32x4.bitmask, and v128.any_true
      (local.set $acc
        (i32.add
          (i32.rotl (local.get $acc) (i32.const 5))
          (i32.xor
            (i32.add
              (i32.add (i32x4.all_true (local.get $clamped)) (v128.any_true (local.get $m1)))
              (i32.shl (i32x4.bitmask (v128.xor (local.get $m2) (local.get $m3))) (i32.const 2))
            )
            (i32.add
              (i32.shl (i32x4.bitmask (v128.xor (local.get $m4) (local.get $m6))) (i32.const 8))
              (i32.shl (i32x4.bitmask (v128.xor (local.get $m7) (local.get $m9))) (i32.const 14))
            )
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $i32_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 2: i64x2 Widening 32x32->64 PolyMAC, ARX & All-6 Comparison Engine
  ;; ----------------------------------------------------------------------------
  (func $stage_i64x2 (param $round i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $s32 v128)
    (local $k32 v128)
    (local $s64 v128)
    (local $e64 v128)
    (local $m64 v128)
    (local $x v128)
    (local $y v128)
    (local $c0 v128)
    (local $c1 v128)
    (local $c2 v128)
    (local $c3 v128)
    (local $c4 v128)
    (local $c5 v128)
    (local $l0 i64)
    (local $l1 i64)
    (local $acc i32)

    (local.set $acc (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $i64_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))
      (local.set $s32 (v128.load (i32.add (i32.const 0x2000) (local.get $off))))
      (local.set $k32 (v128.load (i32.add (i32.const 0x6000) (local.get $off))))
      (local.set $s64 (v128.load (i32.add (i32.const 0x4000) (local.get $off))))

      ;; All 4 i64x2.extend_*_i32x4_* instructions
      (local.set $e64
        (i64x2.add
          (i64x2.sub (i64x2.extend_low_i32x4_s (local.get $s32)) (i64x2.extend_high_i32x4_s (local.get $s32)))
          (i64x2.add (i64x2.extend_low_i32x4_u (local.get $k32)) (i64x2.extend_high_i32x4_u (local.get $k32)))
        )
      )

      ;; All 4 i64x2.extmul_*_i32x4_* widening 32x32->64 multipliers
      (local.set $m64
        (v128.xor
          (i64x2.add (i64x2.extmul_low_i32x4_s (local.get $s32) (local.get $k32)) (i64x2.extmul_high_i32x4_s (local.get $s32) (local.get $k32)))
          (i64x2.sub (i64x2.extmul_low_i32x4_u (local.get $s32) (local.get $k32)) (i64x2.extmul_high_i32x4_u (local.get $s32) (local.get $k32)))
        )
      )

      ;; 64-bit ARX + polynomial multiply + abs/neg + all 3 shifts
      (local.set $x
        (i64x2.add
          (i64x2.mul (i64x2.add (local.get $s64) (local.get $e64)) (v128.const i64x2 0xBF58476D1CE4E5B9 0x94D049BB133111EB))
          (local.get $m64)
        )
      )
      (local.set $x (v128.xor (i64x2.shl (local.get $x) (i32.const 13)) (i64x2.shr_u (local.get $x) (i32.const 51))))
      (local.set $y (i64x2.sub (i64x2.abs (local.get $m64)) (i64x2.shr_s (local.get $s64) (i32.const 7))))
      (local.set $y (i64x2.add (i64x2.neg (local.get $y)) (i64x2.splat (i64.extend_i32_u (local.get $round)))))

      ;; Exercise ALL 6 i64x2 comparison opcodes: eq, ne, lt_s, gt_s, le_s, ge_s
      (local.set $c0 (i64x2.eq (local.get $x) (local.get $y)))
      (local.set $c1 (i64x2.ne (local.get $x) (local.get $s64)))
      (local.set $c2 (i64x2.lt_s (local.get $x) (local.get $y)))
      (local.set $c3 (i64x2.gt_s (local.get $m64) (local.get $e64)))
      (local.set $c4 (i64x2.le_s (local.get $y) (local.get $s64)))
      (local.set $c5 (i64x2.ge_s (local.get $x) (local.get $e64)))

      ;; Branchless combine & cross-lane extract_lane / replace_lane
      (local.set $x
        (v128.bitselect
          (i64x2.add (local.get $x) (local.get $y))
          (v128.xor (local.get $x) (local.get $m64))
          (v128.or (local.get $c2) (local.get $c3))
        )
      )
      (local.set $l0 (i64x2.extract_lane 0 (local.get $x)))
      (local.set $l1 (i64x2.extract_lane 1 (local.get $x)))
      (local.set $x (i64x2.replace_lane 1 (local.get $x) (i64.xor (local.get $l1) (i64.rotr (local.get $l0) (i64.const 19)))))

      ;; Store updated i64x2 PolyMAC state & feed back into telemetry buffer for next round
      (v128.store (i32.add (i32.const 0x4000) (local.get $off)) (local.get $x))
      (v128.store (local.get $off) (v128.xor (v128.load (local.get $off)) (local.get $x)))

      ;; Exercise i64x2.all_true and i64x2.bitmask
      (local.set $acc
        (i32.add
          (i32.rotl (local.get $acc) (i32.const 7))
          (i32.xor
            (i32.add
              (i64x2.all_true (local.get $x))
              (i32.shl (i64x2.bitmask (v128.xor (local.get $c0) (local.get $c1))) (i32.const 2))
            )
            (i32.add
              (i32.shl (i64x2.bitmask (v128.xor (local.get $c2) (local.get $c3))) (i32.const 6))
              (i32.shl (i64x2.bitmask (v128.xor (local.get $c4) (local.get $c5))) (i32.const 10))
            )
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $i64_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: 16 coupled i32x4 + i64x2 rounds + checksum
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $hash i32)
    (local $ptr i32)

    (call $init_state)
    (local.set $hash (i32.const 2166136261))

    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $hash (call $fnv1a (local.get $hash) (call $stage_i32x4 (local.get $round))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $stage_i64x2 (local.get $round))))

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 16)))
    )

    ;; Fold final i32x4 and i64x2 state buffers (0x2000..0x6000)
    (local.set $ptr (i32.const 0x2000))
    (loop $hash_mem
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_mem (i32.lt_u (local.get $ptr) (i32.const 0x6000)))
    )

    (local.get $hash)
  )
)

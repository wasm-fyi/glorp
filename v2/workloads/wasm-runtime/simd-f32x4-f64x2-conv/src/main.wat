(module
  ;; ============================================================================
  ;; Mixed-Precision IEEE-754 SIMD128 Kinematics & Quantization Pipeline (Wasm 2.0)
  ;; Exercises EVERY f32x4, f64x2, and float<->int / f32<->f64 SIMD128 opcode:
  ;;   f32x4: splat, extract_lane, replace_lane,
  ;;          eq, ne, lt, gt, le, ge,
  ;;          abs, neg, sqrt, ceil, floor, trunc, nearest,
  ;;          add, sub, mul, div, min, max, pmin, pmax
  ;;   f64x2: splat, extract_lane, replace_lane,
  ;;          eq, ne, lt, gt, le, ge,
  ;;          abs, neg, sqrt, ceil, floor, trunc, nearest,
  ;;          add, sub, mul, div, min, max, pmin, pmax
  ;;   Conv : i32x4.trunc_sat_f32x4_s, i32x4.trunc_sat_f32x4_u,
  ;;          f32x4.convert_i32x4_s, f32x4.convert_i32x4_u,
  ;;          i32x4.trunc_sat_f64x2_s_zero, i32x4.trunc_sat_f64x2_u_zero,
  ;;          f64x2.convert_low_i32x4_s, f64x2.convert_low_i32x4_u,
  ;;          f32x4.demote_f64x2_zero, f64x2.promote_low_f32x4
  ;; Pure, zero imports, strictly idempotent and NaN-free across engines.
  ;; ============================================================================

  ;; 1 page (64 KiB) linear memory:
  ;;   0x0000..0x2000 : 512 f32x4 particle positions (8192 B)
  ;;   0x2000..0x4000 : 512 f32x4 particle velocities (8192 B)
  ;;   0x4000..0x6000 : 512 i32x4 seed / quantized integer states (8192 B)
  ;;   0x6000..0x8000 : 512 f64x2 double-precision orbital coords (8192 B)
  ;;   0x8000..0xA000 : 512 f64x2 double-precision momenta (8192 B)
  ;;   0xA000..0xC000 : 512 i32x4 voxel quantization & mask output (8192 B)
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
  ;; Initialize 512 particles from deterministic integer seeds via SIMD conversions:
  ;;   f32x4.convert_i32x4_s, f32x4.convert_i32x4_u,
  ;;   f64x2.convert_low_i32x4_s, f64x2.convert_low_i32x4_u
  ;; ----------------------------------------------------------------------------
  (func $init_particles
    (local $i i32)
    (local $off i32)
    (local $rng i32)
    (local $iv v128)
    (local $uv v128)
    (local $pos v128)
    (local $vel v128)
    (local $orb v128)
    (local $mom v128)

    (local.set $rng (i32.const 0x1B873593))
    (local.set $i (i32.const 0))
    (loop $init_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))

      ;; Generate 4 signed/unsigned 32-bit integer coordinates
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $iv
        (i32x4.sub
          (v128.and
            (i32x4.add
              (i32x4.splat (local.get $rng))
              (v128.const i32x4 0 1013904223 1664525 22695477)
            )
            (v128.const i32x4 2047 2047 2047 2047)
          )
          (v128.const i32x4 1024 1024 1024 1024)
        )
      )
      (local.set $uv
        (v128.and
          (i32x4.add (i32x4.splat (i32.rotl (local.get $rng) (i32.const 7))) (i32x4.splat (local.get $i)))
          (v128.const i32x4 1023 1023 1023 1023)
        )
      )

      ;; Convert signed/unsigned integers to f32x4 position & velocity
      (local.set $pos (f32x4.mul (f32x4.convert_i32x4_s (local.get $iv)) (f32x4.splat (f32.const 0.125))))
      (local.set $vel
        (f32x4.sub
          (f32x4.mul (f32x4.convert_i32x4_u (local.get $uv)) (f32x4.splat (f32.const 0.03125)))
          (f32x4.splat (f32.const 16.0))
        )
      )

      ;; Convert low two integer lanes directly to f64x2 orbital state & momentum
      (local.set $orb (f64x2.mul (f64x2.convert_low_i32x4_s (local.get $iv)) (f64x2.splat (f64.const 0.0625))))
      (local.set $mom
        (f64x2.sub
          (f64x2.mul (f64x2.convert_low_i32x4_u (local.get $uv)) (f64x2.splat (f64.const 0.015625)))
          (f64x2.splat (f64.const 8.0))
        )
      )

      (v128.store (local.get $off) (local.get $pos))
      (v128.store (i32.add (i32.const 0x2000) (local.get $off)) (local.get $vel))
      (v128.store (i32.add (i32.const 0x4000) (local.get $off)) (local.get $iv))
      (v128.store (i32.add (i32.const 0x6000) (local.get $off)) (local.get $orb))
      (v128.store (i32.add (i32.const 0x8000) (local.get $off)) (local.get $mom))
      (v128.store (i32.add (i32.const 0xA000) (local.get $off)) (v128.const i32x4 0 0 0 0))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 1: Single-Precision f32x4 Kinematics, Rounding & Comparison Classifier
  ;; Exercises EVERY f32x4 opcode:
  ;;   splat, extract_lane, replace_lane, abs, neg, sqrt, ceil, floor, trunc,
  ;;   nearest, add, sub, mul, div, min, max, pmin, pmax, eq, ne, lt, gt, le, ge
  ;; ----------------------------------------------------------------------------
  (func $step_f32x4 (param $step i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $pos v128)
    (local $vel v128)
    (local $dt v128)
    (local $inv_r v128)
    (local $force v128)
    (local $new_pos v128)
    (local $new_vel v128)
    (local $snapped v128)
    (local $clamped v128)
    (local $m_eq v128)
    (local $m_ne v128)
    (local $m_lt v128)
    (local $m_gt v128)
    (local $m_le v128)
    (local $m_ge v128)
    (local $lane_sum f32)
    (local $q_s v128)
    (local $q_u v128)
    (local $mask_acc i32)

    (local.set $dt (f32x4.splat (f32.const 0.0625)))
    (local.set $mask_acc (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $f32_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))
      (local.set $pos (v128.load (local.get $off)))
      (local.set $vel (v128.load (i32.add (i32.const 0x2000) (local.get $off))))

      ;; Central attractive force: F = -pos / sqrt(|pos| + 1.0)
      (local.set $inv_r
        (f32x4.div
          (f32x4.splat (f32.const 1.5))
          (f32x4.sqrt (f32x4.add (f32x4.abs (local.get $pos)) (f32x4.splat (f32.const 1.0))))
        )
      )
      (local.set $force (f32x4.mul (f32x4.neg (local.get $pos)) (local.get $inv_r)))

      ;; Symplectic velocity & position update
      (local.set $new_vel (f32x4.add (local.get $vel) (f32x4.mul (local.get $force) (local.get $dt))))
      (local.set $new_pos (f32x4.add (local.get $pos) (f32x4.mul (local.get $new_vel) (local.get $dt))))

      ;; Clamp inside bounding box [-128, 128] using min, max, pmin, pmax
      (local.set $clamped
        (f32x4.pmax
          (f32x4.pmin
            (f32x4.max (f32x4.min (local.get $new_pos) (f32x4.splat (f32.const 128.0))) (f32x4.splat (f32.const -128.0)))
            (f32x4.splat (f32.const 120.5))
          )
          (f32x4.splat (f32.const -120.5))
        )
      )

      ;; Multi-mode grid snapping exercising ceil, floor, trunc, nearest
      (local.set $snapped
        (f32x4.mul
          (f32x4.add
            (f32x4.add (f32x4.ceil (local.get $clamped)) (f32x4.floor (local.get $clamped)))
            (f32x4.sub (f32x4.trunc (local.get $new_vel)) (f32x4.nearest (local.get $force)))
          )
          (f32x4.splat (f32.const 0.25))
        )
      )

      ;; Exercise extract_lane and replace_lane for lane-3 energy conservation tag
      (local.set $lane_sum
        (f32.mul
          (f32.add
            (f32.add (f32x4.extract_lane 0 (local.get $clamped)) (f32x4.extract_lane 1 (local.get $clamped)))
            (f32.add (f32x4.extract_lane 2 (local.get $clamped)) (f32x4.extract_lane 3 (local.get $snapped)))
          )
          (f32.const 0.125)
        )
      )
      (local.set $clamped (f32x4.replace_lane 3 (local.get $clamped) (local.get $lane_sum)))

      ;; Exercise ALL 6 f32x4 comparison opcodes: eq, ne, lt, gt, le, ge
      (local.set $m_eq (f32x4.eq (f32x4.trunc (local.get $clamped)) (f32x4.floor (local.get $clamped))))
      (local.set $m_ne (f32x4.ne (local.get $clamped) (local.get $pos)))
      (local.set $m_lt (f32x4.lt (local.get $clamped) (local.get $snapped)))
      (local.set $m_gt (f32x4.gt (local.get $new_vel) (f32x4.splat (f32.const 0.0))))
      (local.set $m_le (f32x4.le (f32x4.abs (local.get $clamped)) (f32x4.splat (f32.const 64.0))))
      (local.set $m_ge (f32x4.ge (local.get $new_pos) (f32x4.neg (local.get $new_vel))))

      ;; Branchless damping select based on comparison masks
      (local.set $new_vel
        (v128.bitselect
          (f32x4.mul (local.get $new_vel) (f32x4.splat (f32.const 0.9375)))
          (local.get $new_vel)
          (v128.and (local.get $m_le) (local.get $m_ne))
        )
      )
      (local.set $clamped
        (v128.bitselect
          (local.get $clamped)
          (f32x4.mul (f32x4.add (local.get $clamped) (local.get $snapped)) (f32x4.splat (f32.const 0.5)))
          (v128.or (local.get $m_lt) (local.get $m_gt))
        )
      )

      ;; Saturating quantization f32x4 -> i32x4 (both signed and unsigned)
      ;; Scale periodically to also exercise finite-overflow saturation clamping
      (local.set $q_s
        (i32x4.trunc_sat_f32x4_s
          (f32x4.mul (local.get $clamped) (f32x4.splat (f32.const 64.0)))
        )
      )
      (local.set $q_u
        (i32x4.trunc_sat_f32x4_u
          (f32x4.mul
            (f32x4.add (local.get $snapped) (f32x4.splat (f32.const 16.0)))
            (f32x4.splat (f32.const 32.0))
          )
        )
      )

      ;; Store updated particle states & quantized voxel coordinates
      (v128.store (local.get $off) (local.get $clamped))
      (v128.store (i32.add (i32.const 0x2000) (local.get $off)) (local.get $new_vel))
      (v128.store (i32.add (i32.const 0x4000) (local.get $off)) (v128.xor (local.get $q_s) (local.get $q_u)))

      ;; Fold all 6 comparison bitmasks deterministically
      (local.set $mask_acc
        (i32.add
          (i32.rotl (local.get $mask_acc) (i32.const 3))
          (i32.xor
            (i32.add
              (i32.shl (i32x4.bitmask (local.get $m_eq)) (i32.const 0))
              (i32.shl (i32x4.bitmask (local.get $m_ne)) (i32.const 4))
            )
            (i32.add
              (i32.shl (i32x4.bitmask (local.get $m_lt)) (i32.const 8))
              (i32.add
                (i32.shl (i32x4.bitmask (local.get $m_gt)) (i32.const 12))
                (i32.add
                  (i32.shl (i32x4.bitmask (local.get $m_le)) (i32.const 16))
                  (i32.shl (i32x4.bitmask (local.get $m_ge)) (i32.const 20))
                )
              )
            )
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $f32_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (i32.xor (local.get $mask_acc) (local.get $step))
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 2: Double-Precision f64x2 Symplectic Corrector & Precision Bridge
  ;; Exercises EVERY f64x2 opcode + promote_low / demote / trunc_sat_f64x2_*_zero:
  ;;   splat, extract_lane, replace_lane, abs, neg, sqrt, ceil, floor, trunc,
  ;;   nearest, add, sub, mul, div, min, max, pmin, pmax, eq, ne, lt, gt, le, ge,
  ;;   f64x2.promote_low_f32x4, f32x4.demote_f64x2_zero,
  ;;   i32x4.trunc_sat_f64x2_s_zero, i32x4.trunc_sat_f64x2_u_zero
  ;; ----------------------------------------------------------------------------
  (func $step_f64x2 (param $step i32) (result i32)
    (local $i i32)
    (local $off i32)
    (local $pos_f32 v128)
    (local $hi_f32 v128)
    (local $p_lo v128)
    (local $p_hi v128)
    (local $orb v128)
    (local $mom v128)
    (local $grad v128)
    (local $orb_new v128)
    (local $mom_new v128)
    (local $rnd v128)
    (local $clamp v128)
    (local $m_eq v128)
    (local $m_ne v128)
    (local $m_lt v128)
    (local $m_gt v128)
    (local $m_le v128)
    (local $m_ge v128)
    (local $d0 f64)
    (local $d1 f64)
    (local $dem_lo v128)
    (local $dem_hi v128)
    (local $rebuilt_f32 v128)
    (local $qs64 v128)
    (local $qu64 v128)
    (local $sat_probe v128)
    (local $acc i32)

    (local.set $acc (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $f64_loop
      (local.set $off (i32.shl (local.get $i) (i32.const 4)))

      ;; Load f32x4 particle position and promote low & high halves to f64x2
      (local.set $pos_f32 (v128.load (local.get $off)))
      (local.set $hi_f32 (i8x16.shuffle 8 9 10 11 12 13 14 15 0 1 2 3 4 5 6 7 (local.get $pos_f32) (local.get $pos_f32)))
      (local.set $p_lo (f64x2.promote_low_f32x4 (local.get $pos_f32)))
      (local.set $p_hi (f64x2.promote_low_f32x4 (local.get $hi_f32)))

      (local.set $orb (v128.load (i32.add (i32.const 0x6000) (local.get $off))))
      (local.set $mom (v128.load (i32.add (i32.const 0x8000) (local.get $off))))

      ;; Couple f64x2 orbital state with promoted f32x4 particle coordinates
      (local.set $grad
        (f64x2.div
          (f64x2.sub (local.get $p_lo) (local.get $orb))
          (f64x2.sqrt (f64x2.add (f64x2.abs (local.get $p_hi)) (f64x2.splat (f64.const 1.25))))
        )
      )
      (local.set $mom_new
        (f64x2.add
          (f64x2.mul (local.get $mom) (f64x2.splat (f64.const 0.96875)))
          (f64x2.mul (f64x2.neg (local.get $grad)) (f64x2.splat (f64.const 0.125)))
        )
      )
      (local.set $orb_new (f64x2.add (local.get $orb) (f64x2.mul (local.get $mom_new) (f64x2.splat (f64.const 0.0625)))))

      ;; Bounds clamping using all 4 f64x2 min/max ops: min, max, pmin, pmax
      (local.set $clamp
        (f64x2.pmax
          (f64x2.pmin
            (f64x2.max (f64x2.min (local.get $orb_new) (f64x2.splat (f64.const 256.0))) (f64x2.splat (f64.const -256.0)))
            (f64x2.splat (f64.const 240.25))
          )
          (f64x2.splat (f64.const -240.25))
        )
      )

      ;; Exercise ALL 4 f64x2 rounding opcodes: ceil, floor, trunc, nearest
      (local.set $rnd
        (f64x2.mul
          (f64x2.add
            (f64x2.sub (f64x2.ceil (local.get $clamp)) (f64x2.floor (local.get $mom_new)))
            (f64x2.add (f64x2.trunc (local.get $grad)) (f64x2.nearest (local.get $p_hi)))
          )
          (f64x2.splat (f64.const 0.25))
        )
      )

      ;; Exercise f64x2.extract_lane & f64x2.replace_lane
      (local.set $d0 (f64x2.extract_lane 0 (local.get $clamp)))
      (local.set $d1 (f64x2.extract_lane 1 (local.get $rnd)))
      (local.set $clamp (f64x2.replace_lane 1 (local.get $clamp) (f64.mul (f64.add (local.get $d0) (local.get $d1)) (f64.const 0.5))))

      ;; Exercise ALL 6 f64x2 comparison opcodes: eq, ne, lt, gt, le, ge
      (local.set $m_eq (f64x2.eq (f64x2.trunc (local.get $clamp)) (f64x2.floor (local.get $clamp))))
      (local.set $m_ne (f64x2.ne (local.get $clamp) (local.get $orb)))
      (local.set $m_lt (f64x2.lt (local.get $clamp) (local.get $p_lo)))
      (local.set $m_gt (f64x2.gt (local.get $mom_new) (f64x2.splat (f64.const 0.0))))
      (local.set $m_le (f64x2.le (f64x2.abs (local.get $grad)) (f64x2.splat (f64.const 32.0))))
      (local.set $m_ge (f64x2.ge (local.get $orb_new) (f64x2.neg (local.get $rnd))))

      ;; Blend refined f64x2 state using comparison masks
      (local.set $clamp
        (v128.bitselect
          (local.get $clamp)
          (f64x2.mul (f64x2.add (local.get $clamp) (local.get $p_lo)) (f64x2.splat (f64.const 0.5)))
          (v128.or (local.get $m_le) (local.get $m_lt))
        )
      )

      ;; Demote refined f64x2 pairs back to f32x4 via f32x4.demote_f64x2_zero
      (local.set $dem_lo (f32x4.demote_f64x2_zero (local.get $clamp)))
      (local.set $dem_hi (f32x4.demote_f64x2_zero (f64x2.mul (f64x2.add (local.get $p_hi) (local.get $rnd)) (f64x2.splat (f64.const 0.5)))))
      (local.set $rebuilt_f32
        (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $dem_lo) (local.get $dem_hi))
      )

      ;; Feed demoted correction back into f32x4 positions
      (v128.store (local.get $off)
        (f32x4.mul (f32x4.add (local.get $pos_f32) (local.get $rebuilt_f32)) (f32x4.splat (f32.const 0.5)))
      )
      (v128.store (i32.add (i32.const 0x6000) (local.get $off)) (local.get $clamp))
      (v128.store (i32.add (i32.const 0x8000) (local.get $off)) (local.get $mom_new))

      ;; Saturating f64x2 -> i32x4 zero-extended conversions (both _s_zero and _u_zero)
      ;; Include a finite large-scale probe every 16th item to hit saturation boundaries cleanly
      (local.set $sat_probe
        (v128.bitselect
          (f64x2.mul (local.get $clamp) (f64x2.splat (f64.const 1.0e11)))
          (f64x2.mul (local.get $clamp) (f64x2.splat (f64.const 256.0)))
          (i64x2.splat (i64.extend_i32_s (i32.sub (i32.const 0) (i32.eqz (i32.and (local.get $i) (i32.const 15))))))
        )
      )
      (local.set $qs64 (i32x4.trunc_sat_f64x2_s_zero (local.get $sat_probe)))
      (local.set $qu64 (i32x4.trunc_sat_f64x2_u_zero (f64x2.add (local.get $sat_probe) (f64x2.splat (f64.const 4096.0)))))

      ;; Store combined voxel + saturation record in 0xA000..0xC000
      (v128.store (i32.add (i32.const 0xA000) (local.get $off))
        (v128.xor
          (v128.load (i32.add (i32.const 0x4000) (local.get $off)))
          (i8x16.shuffle 0 1 2 3 4 5 6 7 16 17 18 19 20 21 22 23 (local.get $qs64) (local.get $qu64))
        )
      )

      ;; Fold all 6 f64x2 comparison bitmasks
      (local.set $acc
        (i32.add
          (i32.rotl (local.get $acc) (i32.const 5))
          (i32.xor
            (i32.add
              (i32.shl (i64x2.bitmask (local.get $m_eq)) (i32.const 0))
              (i32.shl (i64x2.bitmask (local.get $m_ne)) (i32.const 2))
            )
            (i32.add
              (i32.shl (i64x2.bitmask (local.get $m_lt)) (i32.const 4))
              (i32.add
                (i32.shl (i64x2.bitmask (local.get $m_gt)) (i32.const 6))
                (i32.add
                  (i32.shl (i64x2.bitmask (local.get $m_le)) (i32.const 8))
                  (i32.shl (i64x2.bitmask (local.get $m_ge)) (i32.const 10))
                )
              )
            )
          )
        )
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $f64_loop (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (i32.xor (local.get $acc) (local.get $step))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: 16 mixed-precision steps + FNV-1a checksum
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i32)
    (local $step i32)
    (local $hash i32)
    (local $ptr i32)

    (call $init_particles)
    (local.set $hash (i32.const 2166136261))

    (local.set $step (i32.const 0))
    (loop $sim
      (local.set $hash (call $fnv1a (local.get $hash) (call $step_f32x4 (local.get $step))))
      (local.set $hash (call $fnv1a (local.get $hash) (call $step_f64x2 (local.get $step))))

      (local.set $step (i32.add (local.get $step) (i32.const 1)))
      (br_if $sim (i32.lt_u (local.get $step) (i32.const 16)))
    )

    ;; Fold quantized integer voxel states (0x4000..0x6000) and final records (0xA000..0xC000)
    (local.set $ptr (i32.const 0x4000))
    (loop $hash_q1
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_q1 (i32.lt_u (local.get $ptr) (i32.const 0x6000)))
    )

    (local.set $ptr (i32.const 0xA000))
    (loop $hash_q2
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))
      (br_if $hash_q2 (i32.lt_u (local.get $ptr) (i32.const 0xC000)))
    )

    (local.get $hash)
  )
)

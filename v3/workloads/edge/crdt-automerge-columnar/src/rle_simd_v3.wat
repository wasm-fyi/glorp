(module
  (import "main" "memory" (memory $m0 i64 256 512))

  ;; Relaxed-SIMD vectorized equal-run counter over u32 actor column in Memory64
  (func (export "rle_simd_count_runs") (param $ptr i64) (param $len i64) (result i64)
    (local $i i64)
    (local $runs i64)
    (local $off i64)
    (local $prev v128)
    (local $curr v128)
    (local $mask v128)
    (local $ones v128)
    (local $acc v128)
    (if (i64.eqz (local.get $len))
      (then (return (i64.const 0)))
    )
    (local.set $runs (i64.const 1))
    (local.set $i (i64.const 1))
    (local.set $acc (v128.const i32x4 0 0 0 0))
    (block $vec_done
      (loop $vec_loop
        (br_if $vec_done (i64.gt_u (i64.add (local.get $i) (i64.const 4)) (local.get $len)))
        (local.set $off (i64.add (local.get $ptr) (i64.shl (local.get $i) (i64.const 2))))
        (local.set $prev (v128.load $m0 (i64.sub (local.get $off) (i64.const 4))))
        (local.set $curr (v128.load $m0 (local.get $off)))
        (local.set $mask (i32x4.ne (local.get $prev) (local.get $curr)))
        (local.set $ones
          (i32x4.relaxed_laneselect
            (v128.const i32x4 1 1 1 1)
            (v128.const i32x4 0 0 0 0)
            (local.get $mask)))
        (local.set $acc (i32x4.add (local.get $acc) (local.get $ones)))
        (local.set $i (i64.add (local.get $i) (i64.const 4)))
        (br $vec_loop)
      )
    )
    (local.set $runs
      (i64.add (local.get $runs)
        (i64.extend_i32_u
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $acc)) (i32x4.extract_lane 1 (local.get $acc)))
            (i32.add (i32x4.extract_lane 2 (local.get $acc)) (i32x4.extract_lane 3 (local.get $acc)))))))
    (block $tail_done
      (loop $tail_loop
        (br_if $tail_done (i64.ge_u (local.get $i) (local.get $len)))
        (local.set $off (i64.add (local.get $ptr) (i64.shl (local.get $i) (i64.const 2))))
        (if (i32.ne
              (i32.load $m0 (local.get $off))
              (i32.load $m0 (i64.sub (local.get $off) (i64.const 4))))
          (then (local.set $runs (i64.add (local.get $runs) (i64.const 1))))
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $tail_loop)
      )
    )
    (local.get $runs)
  )

  ;; Relaxed-SIMD i8x16/i7x16 dot-product checksum over Memory64 column buffers (100% integer bit-exact)
  (func (export "rle_simd_column_score") (param $ptr i64) (param $len i64) (result i64)
    (local $i i64)
    (local $acc v128)
    (local $v v128)
    (local $w v128)
    (local $sum i64)
    (local.set $acc (v128.const i32x4 0 0 0 0))
    (local.set $w (v128.const i8x16 1 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53))
    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.gt_u (i64.add (local.get $i) (i64.const 16)) (local.get $len)))
        ;; Mask high bit so i7x16 operand is strictly in [0, 127] (100% deterministic across ARM/x86)
        (local.set $v (v128.and (v128.load $m0 (i64.add (local.get $ptr) (local.get $i))) (v128.const i8x16 127 127 127 127 127 127 127 127 127 127 127 127 127 127 127 127)))
        (local.set $acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $w) (local.get $v) (local.get $acc)))
        (local.set $i (i64.add (local.get $i) (i64.const 16)))
        (br $lp)
      )
    )
    (local.set $sum
      (i64.extend_i32_u
        (i32.add
          (i32.add (i32x4.extract_lane 0 (local.get $acc)) (i32x4.extract_lane 1 (local.get $acc)))
          (i32.add (i32x4.extract_lane 2 (local.get $acc)) (i32x4.extract_lane 3 (local.get $acc))))))
    (block $tail_done
      (loop $tail_lp
        (br_if $tail_done (i64.ge_u (local.get $i) (local.get $len)))
        (local.set $sum (i64.add (local.get $sum) (i64.extend_i32_u (i32.load8_u $m0 (i64.add (local.get $ptr) (local.get $i))))))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $tail_lp)
      )
    )
    (local.get $sum)
  )
)

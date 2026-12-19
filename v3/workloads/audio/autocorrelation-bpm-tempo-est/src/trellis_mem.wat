(module
  ;; Wasm 3.0 memory64 + multi-memory + relaxed-simd beat trellis & comb-filter ACF module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Memory 1 ($trellis_mem, 64-bit, 8 pages = 512 KiB):
  ;;   [0x00000 .. 0x10000): DP cumulative scores (6400 x f32)
  ;;   [0x10000 .. 0x20000): DP beat backpointers   (6400 x i32)
  (memory $trellis_mem i64 8)

  (global $SCORE_BASE i64 (i64.const 0))
  (global $BACKPTR_BASE i64 (i64.const 0x10000))

  (func (export "trellis_reset")
    (memory.fill $trellis_mem (i64.const 0) (i32.const 0) (i64.const 0x20000))
  )

  (func (export "trellis_store_dp") (param $t i32) (param $cum_score f32) (param $backptr i32)
    (local $off i64)
    (local.set $off (i64.shl (i64.extend_i32_u (local.get $t)) (i64.const 2)))
    (f32.store $trellis_mem (i64.add (global.get $SCORE_BASE) (local.get $off)) (local.get $cum_score))
    (i32.store $trellis_mem (i64.add (global.get $BACKPTR_BASE) (local.get $off)) (local.get $backptr))
  )

  (func (export "trellis_load_score") (param $t i32) (result f32)
    (f32.load $trellis_mem
      (i64.add (global.get $SCORE_BASE) (i64.shl (i64.extend_i32_u (local.get $t)) (i64.const 2))))
  )

  (func (export "trellis_load_backptr") (param $t i32) (result i32)
    (i32.load $trellis_mem
      (i64.add (global.get $BACKPTR_BASE) (i64.shl (i64.extend_i32_u (local.get $t)) (i64.const 2))))
  )

  ;; 4-wide Wasm 3.0 relaxed-simd FMA autocorrelation dot-product over ODF window in $m0
  (func (export "trellis_comb_acf_4x")
    (param $odf_ptr i64) (param $win_start i32) (param $count i32) (param $lag i32)
    (result f32)
    (local $i i32)
    (local $p0 i64)
    (local $p1 i64)
    (local $acc v128)
    (local $v0 v128)
    (local $v1 v128)
    (local $sum f32)

    (local.set $acc (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $p0
      (i64.add (local.get $odf_ptr) (i64.shl (i64.extend_i32_u (local.get $win_start)) (i64.const 2))))
    (local.set $p1
      (i64.add (local.get $p0) (i64.shl (i64.extend_i32_u (local.get $lag)) (i64.const 2))))

    (local.set $i (i32.const 0))
    (block $vec_done
      (loop $vec_lp
        (br_if $vec_done (i32.gt_u (i32.add (local.get $i) (i32.const 4)) (local.get $count)))
        (local.set $v0 (v128.load $m0 (local.get $p0)))
        (local.set $v1 (v128.load $m0 (local.get $p1)))
        (local.set $acc (f32x4.relaxed_madd (local.get $v0) (local.get $v1) (local.get $acc)))
        (local.set $p0 (i64.add (local.get $p0) (i64.const 16)))
        (local.set $p1 (i64.add (local.get $p1) (i64.const 16)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $vec_lp)
      )
    )

    (local.set $sum
      (f32.add
        (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
        (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc)))))

    (block $tail_done
      (loop $tail_lp
        (br_if $tail_done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $sum
          (f32.add (local.get $sum)
            (f32.mul (f32.load $m0 (local.get $p0)) (f32.load $m0 (local.get $p1)))))
        (local.set $p0 (i64.add (local.get $p0) (i64.const 4)))
        (local.set $p1 (i64.add (local.get $p1) (i64.const 4)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $tail_lp)
      )
    )
    (local.get $sum)
  )
)

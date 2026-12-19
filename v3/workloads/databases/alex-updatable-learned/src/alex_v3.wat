(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; extended-const constant offset calculation in memory64
  (global $alex_const_salt i64 (i64.add (i64.mul (i64.const 0x9e3779b9) (i64.const 0x100000001)) (i64.const 0x7f4a7c15)))

  ;; multi-value return (count_occupied: i32, bitmap_mix: i64) over memory64 bitmap
  (func (export "alex_bitmap_stats") (param $bm_ptr i64) (param $n_words i32) (result i32 i64)
    (local $i i32)
    (local $cnt i32)
    (local $h i64)
    (local $w i64)
    (local.set $h (global.get $alex_const_salt))
    (local.set $i (i32.const 0))
    (local.set $cnt (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n_words)))
        (local.set $w (i64.load $m0 (i64.add (local.get $bm_ptr) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))))
        (local.set $cnt (i32.add (local.get $cnt) (i32.wrap_i64 (i64.popcnt (local.get $w)))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $w)) (i64.const 0x100000001b3)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $cnt)
    (local.get $h)
  )

  (func (export "alex_bitmap_digest") (param $bm_ptr i64) (param $n_words i32) (result i64)
    (local $cnt i32)
    (local $h i64)
    (call $alex_bitmap_stats_wrap (local.get $bm_ptr) (local.get $n_words))
  )

  (func $alex_bitmap_stats_wrap (param $bm_ptr i64) (param $n_words i32) (result i64)
    (local $cnt i32)
    (local $h i64)
    (call 0 (local.get $bm_ptr) (local.get $n_words))
    (local.set $h)
    (local.set $cnt)
    (i64.xor (local.get $h) (i64.shl (i64.extend_i32_u (local.get $cnt)) (i64.const 40)))
  )
)

(module
  (import "main" "memory" (memory $m0 i64 1))
  (memory $hint_mem i64 8)

  (global $GLYPH_BASE i64 (i64.const 4096))
  (global $GLYPH_STRIDE i64 (i64.const 4096))
  (global $total_bytes (mut i64) (i64.const 0))

  (func (export "hint_mem_reset")
    (global.set $total_bytes (i64.const 0))
    (memory.fill $hint_mem (i64.const 0) (i32.const 0) (i64.const 262144))
  )

  (func (export "hint_mem_store_blues") (param $src i64) (param $bytes i64)
    (memory.copy $hint_mem $m0 (i64.const 0) (local.get $src) (local.get $bytes))
    (global.set $total_bytes (i64.add (global.get $total_bytes) (local.get $bytes)))
  )

  (func (export "hint_mem_store_glyph") (param $slot i64) (param $src i64) (param $bytes i64)
    (local $dst i64)
    (local.set $dst
      (i64.add (global.get $GLYPH_BASE) (i64.mul (local.get $slot) (global.get $GLYPH_STRIDE))))
    (memory.copy $hint_mem $m0 (local.get $dst) (local.get $src) (local.get $bytes))
    (global.set $total_bytes (i64.add (global.get $total_bytes) (local.get $bytes)))
  )

  (func (export "hint_mem_hash_all") (result i64)
    (local $off i64)
    (local $h i64)
    (local $v i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $off (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (i64.const 131072)))
        (local.set $v (i64.load $hint_mem (local.get $off)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211)))
        (local.set $off (i64.add (local.get $off) (i64.const 8)))
        (br $lp)
      )
    )
    (i64.xor (local.get $h) (global.get $total_bytes))
  )
)

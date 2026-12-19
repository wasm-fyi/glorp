(module
  ;; Dedicated Wasm 3.0 multi-memory slab for agent preference matrices & compatibility graphs
  ;; Memory 0 ($m0): imported C linear memory
  ;; Memory 1 ($pref_mem): 512 KiB preference/compatibility slab (8 pages)
  (import "env" "memory" (memory $m0 1))
  (memory $pref_mem 8)

  (global $writes (mut i32) (i32.const 0))
  (global $reads (mut i32) (i32.const 0))

  (func (export "ttc_mem_reset")
    (global.set $writes (i32.const 0))
    (global.set $reads (i32.const 0))
    (memory.fill $pref_mem (i32.const 0) (i32.const 0) (i32.const 524288))
  )

  (func (export "ttc_mem_store") (param $dst_off i32) (param $src_m0 i32) (param $nbytes i32)
    (memory.copy $pref_mem $m0 (local.get $dst_off) (local.get $src_m0) (local.get $nbytes))
    (global.set $writes (i32.add (global.get $writes) (i32.const 1)))
  )

  (func (export "ttc_mem_load") (param $dst_m0 i32) (param $src_off i32) (param $nbytes i32)
    (memory.copy $m0 $pref_mem (local.get $dst_m0) (local.get $src_off) (local.get $nbytes))
    (global.set $reads (i32.add (global.get $reads) (i32.const 1)))
  )

  (func (export "ttc_mem_digest") (param $active_bytes i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $writes))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $reads))) (i64.const 1099511628211)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $active_bytes)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.load $pref_mem (local.get $i))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $loop)
      )
    )
    (local.get $h)
  )
)

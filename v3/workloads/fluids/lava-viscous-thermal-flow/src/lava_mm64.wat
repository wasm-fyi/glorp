(module
  ;; Wasm 3.0 multi-memory + memory64 + extended-const for dual thermal/crust lava heightfields
  (memory $thermal_mem64 i64 4 256)
  (memory $crust_mem 2 64)

  ;; Extended-const arithmetic expressions in global initializers
  (global $field_stride64 i64 (i64.mul (i64.const 4096) (i64.const 4)))
  (global $temp_base64 i64 (i64.add (i64.const 4096) (i64.mul (i64.const 4096) (i64.const 4))))
  (global $crust_base32 i32 (i32.add (i32.const 1024) (i32.mul (i32.const 256) (i32.const 4))))

  (data (memory $crust_mem) (i32.add (i32.const 128) (i32.mul (i32.const 16) (i32.const 4)))
    "\00\00\80\3f\cd\cc\4c\3e\9a\99\99\3e")

  (func (export "lava_mm_reset")
    (memory.fill $thermal_mem64 (i64.const 0) (i32.const 0) (i64.const 65536))
    (memory.fill $crust_mem (i32.const 0) (i32.const 0) (i32.const 65536))
  )

  (func (export "lava_store_dual") (param $idx i64) (param $h f32) (param $temp f32) (param $crust f32)
    (local $off64 i64)
    (local $off32 i32)
    (local.set $off64 (i64.shl (local.get $idx) (i64.const 2)))
    (local.set $off32 (i32.wrap_i64 (local.get $off64)))
    (f32.store $thermal_mem64 (i64.add (i64.const 4096) (local.get $off64)) (local.get $h))
    (f32.store $thermal_mem64 (i64.add (global.get $temp_base64) (local.get $off64)) (local.get $temp))
    (f32.store $crust_mem (i32.add (global.get $crust_base32) (local.get $off32)) (local.get $crust))
  )

  ;; Integrate total crust thickness + thermal enthalpy across both auxiliary memories
  (func (export "lava_mm_thermal_digest") (param $n i64) (result f64)
    (local $i i64)
    (local $off64 i64)
    (local $off32 i32)
    (local $h f32)
    (local $t f32)
    (local $c f32)
    (local $acc f64)
    (local.set $i (i64.const 0))
    (local.set $acc (f64.const 0.0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_s (local.get $i) (local.get $n)))
        (local.set $off64 (i64.shl (local.get $i) (i64.const 2)))
        (local.set $off32 (i32.wrap_i64 (local.get $off64)))
        (local.set $h (f32.load $thermal_mem64 (i64.add (i64.const 4096) (local.get $off64))))
        (local.set $t (f32.load $thermal_mem64 (i64.add (global.get $temp_base64) (local.get $off64))))
        (local.set $c (f32.load $crust_mem (i32.add (global.get $crust_base32) (local.get $off32))))
        (local.set $acc
          (f64.add (local.get $acc)
            (f64.promote_f32
              (f32.add (f32.mul (local.get $h) (f32.mul (local.get $t) (f32.const 0.001)))
                       (f32.mul (local.get $c) (f32.const 2.5))))))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)

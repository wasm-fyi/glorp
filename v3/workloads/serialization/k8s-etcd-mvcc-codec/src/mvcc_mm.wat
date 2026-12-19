(module
  ;; Separated auxiliary memory bank 1 ($bolt_pages): 8 pages = 512 KiB BoltDB key-index & lease page store
  (memory $bolt_pages 8)

  (func (export "bolt_reset")
    (memory.fill $bolt_pages (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "bolt_write_byte") (param $off i32) (param $v i32)
    (i32.store8 $bolt_pages (local.get $off) (local.get $v))
  )

  (func (export "bolt_read_byte") (param $off i32) (result i32)
    (i32.load8_u $bolt_pages (local.get $off))
  )

  (func (export "bolt_write_u32") (param $off i32) (param $v i32)
    (i32.store $bolt_pages (local.get $off) (local.get $v))
  )

  (func (export "bolt_read_u32") (param $off i32) (result i32)
    (i32.load $bolt_pages (local.get $off))
  )

  (func (export "bolt_write_u64") (param $off i32) (param $v i64)
    (i64.store $bolt_pages (local.get $off) (local.get $v))
  )

  (func (export "bolt_read_u64") (param $off i32) (result i64)
    (i64.load $bolt_pages (local.get $off))
  )

  (func (export "bolt_copy_page") (param $dst i32) (param $src i32) (param $len i32)
    (memory.copy $bolt_pages $bolt_pages (local.get $dst) (local.get $src) (local.get $len))
  )

  (func (export "bolt_hash_range") (param $off i32) (param $len i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $bolt_pages (i32.add (local.get $off) (local.get $i))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)

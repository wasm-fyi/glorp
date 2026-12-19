(module
  ;; Memory 1: dedicated out-of-band PickleBuffer storage (4 pages = 256 KiB)
  (memory $oob_mem 4)

  (global $oob_head (mut i32) (i32.const 0))

  (func (export "oob_reset")
    (global.set $oob_head (i32.const 0))
    (memory.fill $oob_mem (i32.const 0) (i32.const 0) (i32.const 16384))
  )

  ;; Allocate len bytes in $oob_mem and return starting offset
  (func (export "oob_alloc") (param $len i32) (result i32)
    (local $off i32)
    (local.set $off (global.get $oob_head))
    (if (i32.gt_u (i32.add (local.get $off) (local.get $len)) (i32.const 262144))
      (then (return (i32.const -1)))
    )
    (global.set $oob_head (i32.add (local.get $off) (local.get $len)))
    (local.get $off)
  )

  (func (export "oob_write_byte") (param $off i32) (param $val i32)
    (i32.store8 $oob_mem (local.get $off) (local.get $val))
  )

  (func (export "oob_read_byte") (param $off i32) (result i32)
    (i32.load8_u $oob_mem (local.get $off))
  )

  ;; Flip/mark a buffer byte in-place to simulate zero-copy readonly/mutable view check
  (func (export "oob_digest_span") (param $off i32) (param $len i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $oob_mem (i32.add (local.get $off) (local.get $i))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)

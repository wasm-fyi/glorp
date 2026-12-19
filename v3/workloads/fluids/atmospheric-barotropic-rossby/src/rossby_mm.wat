(module
  (import "env" "memory" (memory $mem0 1))
  ;; Secondary memory for precomputed associated Legendre tables P_n^m(mu) and H_n^m(mu)
  ;; 253 modes * 32 latitudes = 8096 doubles * 8 bytes = 64768 bytes per table (~2 pages each)
  (memory $leg_mem 4)

  (func (export "rossby_mm_reset")
    (memory.fill $leg_mem (i32.const 0) (i32.const 0) (i32.const 163840))
  )

  ;; P_n^m stored at byte offset [0 .. 65536)
  (func (export "rossby_mm_write_pnm") (param $idx i32) (param $val f64)
    (f64.store $leg_mem (i32.shl (local.get $idx) (i32.const 3)) (local.get $val))
  )

  ;; H_n^m = (1 - mu^2) dP/dmu stored at byte offset [65536 .. 131072)
  (func (export "rossby_mm_write_hnm") (param $idx i32) (param $val f64)
    (f64.store $leg_mem
      (i32.add (i32.const 65536) (i32.shl (local.get $idx) (i32.const 3)))
      (local.get $val))
  )

  (func (export "rossby_mm_read_pnm") (param $idx i32) (result f64)
    (f64.load $leg_mem (i32.shl (local.get $idx) (i32.const 3)))
  )

  (func (export "rossby_mm_read_hnm") (param $idx i32) (result f64)
    (f64.load $leg_mem
      (i32.add (i32.const 65536) (i32.shl (local.get $idx) (i32.const 3))))
  )
)

(module
  (import "env" "memory" (memory $mem0 i64 1))
  ;; Auxiliary memory64 ($scale_mem) holding cumulative diagonal scaling vectors d_row and d_col
  (memory $scale_mem i64 2)

  (func (export "ruiz_aux_reset")
    (memory.fill $scale_mem (i64.const 0) (i32.const 0) (i64.const 65536))
  )

  (func (export "ruiz_aux_save_scales") (param $src i64) (param $aux_off i64) (param $nbytes i64)
    (memory.copy $scale_mem $mem0 (local.get $aux_off) (local.get $src) (local.get $nbytes))
  )

  (func (export "ruiz_aux_load_scales") (param $aux_off i64) (param $dst i64) (param $nbytes i64)
    (memory.copy $mem0 $scale_mem (local.get $dst) (local.get $aux_off) (local.get $nbytes))
  )

  (func (export "ruiz_aux_log_sum") (param $aux_off i64) (param $count i64) (result f64)
    (local $i i64)
    (local $acc f64)
    (local $v f64)
    (local.set $acc (f64.const 0.0))
    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $count)))
        (local.set $v (f64.load $scale_mem (i64.add (local.get $aux_off) (i64.shl (local.get $i) (i64.const 3)))))
        (local.set $acc (f64.add (local.get $acc) (local.get $v)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)

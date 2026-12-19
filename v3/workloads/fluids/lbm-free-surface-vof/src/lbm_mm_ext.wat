(module
  ;; Wasm 3.0 multi-memory + extended-const + tail-call for VOF cell state & mass tracking
  (memory $vof_flag_mem 4 64)
  (memory $lbm_aux_mem 8 64)

  ;; Extended-const arithmetic offset expressions
  (global $eps_base i32 (i32.add (i32.const 4096) (i32.mul (i32.const 8000) (i32.const 4))))
  (global $mass_base i32 (i32.add (i32.const 4096) (i32.mul (i32.const 8000) (i32.const 8))))
  (global $norm_base i32 (i32.mul (i32.const 1024) (i32.const 4)))

  (data (memory $lbm_aux_mem) (i32.add (i32.const 64) (i32.mul (i32.const 16) (i32.const 4)))
    "\ab\aa\aa\3e\55\55\55\3d\e3\38\8e\3c")

  (func (export "vof_mm_reset")
    (memory.fill $vof_flag_mem (i32.const 0) (i32.const 0) (i32.const 131072))
    (memory.fill $lbm_aux_mem (i32.const 0) (i32.const 0) (i32.const 131072))
  )

  (func (export "vof_store_cell") (param $id i32) (param $flag i32) (param $eps f32) (param $mass f32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $id) (i32.const 2)))
    (i32.store $vof_flag_mem (local.get $off) (local.get $flag))
    (f32.store $vof_flag_mem (i32.add (global.get $eps_base) (local.get $off)) (local.get $eps))
    (f32.store $vof_flag_mem (i32.add (global.get $mass_base) (local.get $off)) (local.get $mass))
  )

  (func (export "vof_store_pressure_curv") (param $id i32) (param $rho_a f32) (param $curv f32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $id) (i32.const 3)))
    (f32.store $lbm_aux_mem (i32.add (global.get $norm_base) (local.get $off)) (local.get $rho_a))
    (f32.store $lbm_aux_mem (i32.add (global.get $norm_base) (i32.add (local.get $off) (i32.const 4))) (local.get $curv))
  )

  ;; Tail-recursive VOF liquid mass & interface population accumulator across Memory 1 & Memory 2
  (func $tally_vof_rec (param $i i32) (param $n i32) (param $acc_mass f64) (param $iface_cnt i32) (result f64)
    (local $off i32)
    (local $flag i32)
    (local $m f32)
    (local $curv f32)
    (if (i32.ge_s (local.get $i) (local.get $n))
      (then
        (return (f64.add (local.get $acc_mass) (f64.mul (f64.convert_i32_s (local.get $iface_cnt)) (f64.const 0.01))))
      )
    )
    (local.set $off (i32.shl (local.get $i) (i32.const 2)))
    (local.set $flag (i32.load $vof_flag_mem (local.get $off)))
    (local.set $m (f32.load $vof_flag_mem (i32.add (global.get $mass_base) (local.get $off))))
    (local.set $curv
      (f32.load $lbm_aux_mem
        (i32.add (global.get $norm_base) (i32.add (i32.shl (local.get $i) (i32.const 3)) (i32.const 4)))))
    (if (i32.eq (i32.and (local.get $flag) (i32.const 2)) (i32.const 2))
      (then
        (local.set $iface_cnt (i32.add (local.get $iface_cnt) (i32.const 1)))
        (local.set $acc_mass
          (f64.add (local.get $acc_mass)
            (f64.promote_f32 (f32.add (local.get $m) (f32.mul (f32.abs (local.get $curv)) (f32.const 0.1))))))
      )
      (else
        (local.set $acc_mass (f64.add (local.get $acc_mass) (f64.promote_f32 (local.get $m))))
      )
    )
    (return_call $tally_vof_rec
      (i32.add (local.get $i) (i32.const 1))
      (local.get $n)
      (local.get $acc_mass)
      (local.get $iface_cnt))
  )

  (func (export "vof_mm_tally") (param $n i32) (result f64)
    (return_call $tally_vof_rec (i32.const 0) (local.get $n) (f64.const 0.0) (i32.const 0))
  )
)

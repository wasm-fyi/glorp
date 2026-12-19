(module
  (import "env" "memory" (memory $m0 1))

  ;; Private Wasm 3.0 multi-memory bank holding controllable polytope intervals & velocity profile
  ;; Layout in $poly_mem:
  ;;   0x0000 .. 0x0FFF : Interval1D K[i] = (x_lo, x_hi)  (256 * 16 B)
  ;;   0x1000 .. 0x1FFF : Optimal (x_opt[i], u_opt[i])    (256 * 16 B)
  (memory $poly_mem 1)

  ;; Wasm 3.0 extended-const global offsets
  (global $OFF_K   i32 (i32.const 0))
  (global $OFF_XU  i32 (i32.add (i32.mul (i32.const 256) (i32.const 16)) (i32.const 0)))

  (func (export "topp_mem_reset")
    (memory.fill $poly_mem (i32.const 0) (i32.const 0) (i32.const 8192))
  )

  (func (export "topp_mem_store_grid") (param $idx i32) (param $k_ptr i32) (param $x_val f64) (param $u_val f64)
    (local $off i32)
    (local.set $off (i32.shl (local.get $idx) (i32.const 4)))
    (memory.copy $poly_mem $m0 (i32.add (global.get $OFF_K) (local.get $off)) (local.get $k_ptr) (i32.const 16))
    (f64.store $poly_mem (i32.add (global.get $OFF_XU) (local.get $off)) (local.get $x_val))
    (f64.store $poly_mem (i32.add (global.get $OFF_XU) (i32.add (local.get $off) (i32.const 8))) (local.get $u_val))
  )

  (func (export "topp_mem_profile_digest") (param $n_pts i32) (result i64)
    (local $i i32)
    (local $off i32)
    (local $h i64)
    (local $xlo f64)
    (local $xhi f64)
    (local $xopt f64)
    (local $uopt f64)

    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n_pts)))
        (local.set $off (i32.shl (local.get $i) (i32.const 4)))
        (local.set $xlo (f64.load $poly_mem (i32.add (global.get $OFF_K) (local.get $off))))
        (local.set $xhi (f64.load $poly_mem (i32.add (global.get $OFF_K) (i32.add (local.get $off) (i32.const 8)))))
        (local.set $xopt (f64.load $poly_mem (i32.add (global.get $OFF_XU) (local.get $off))))
        (local.set $uopt (f64.load $poly_mem (i32.add (global.get $OFF_XU) (i32.add (local.get $off) (i32.const 8)))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.trunc_sat_f64_u (f64.mul (local.get $xlo) (f64.const 1000.0)))) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.trunc_sat_f64_u (f64.mul (local.get $xhi) (f64.const 1000.0)))) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.trunc_sat_f64_u (f64.mul (local.get $xopt) (f64.const 10000.0)))) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.trunc_sat_f64_s (f64.mul (local.get $uopt) (f64.const 100.0)))) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)

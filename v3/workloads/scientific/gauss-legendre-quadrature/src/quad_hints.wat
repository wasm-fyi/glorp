(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted convergence tolerance check for adaptive Gauss-Kronrod loop
  ;; (termination is rare relative to subdivision iterations).
  (func (export "quad_check_tol_hinted")
    (param $total_err f64) (param $total_val f64) (param $abs_tol f64) (param $rel_tol f64) (result i32)
    (local $thresh f64)
    (local.set $thresh (f64.max (local.get $abs_tol) (f64.mul (local.get $rel_tol) (f64.abs (local.get $total_val)))))
    (@metadata.code.branch_hint "\00")
    (if (result i32) (f64.le (local.get $total_err) (local.get $thresh))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  ;; Branch-hinted max-heap sift-down over QuadInterval (32 bytes each: a, b, val, err at +24)
  (func (export "quad_heap_sift_down_hinted") (param $arr i32) (param $n i32) (param $idx i32)
    (local $left i32)
    (local $right i32)
    (local $largest i32)
    (local $p_idx i32)
    (local $p_l i32)
    (local $p_r i32)
    (local $p_best i32)
    (local $err_best f64)
    (local $err_cand f64)
    (local $tmp v128)

    (block $done
      (loop $lp
        (local.set $left (i32.add (i32.shl (local.get $idx) (i32.const 1)) (i32.const 1)))
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_s (local.get $left) (local.get $n)))

        (local.set $largest (local.get $idx))
        (local.set $p_best (i32.add (local.get $arr) (i32.shl (local.get $largest) (i32.const 5))))
        (local.set $err_best (f64.load $m0 (i32.add (local.get $p_best) (i32.const 24))))

        (local.set $p_l (i32.add (local.get $arr) (i32.shl (local.get $left) (i32.const 5))))
        (local.set $err_cand (f64.load $m0 (i32.add (local.get $p_l) (i32.const 24))))
        (if (f64.gt (local.get $err_cand) (local.get $err_best))
          (then
            (local.set $largest (local.get $left))
            (local.set $err_best (local.get $err_cand))
          )
        )

        (local.set $right (i32.add (local.get $left) (i32.const 1)))
        (if (i32.lt_s (local.get $right) (local.get $n))
          (then
            (local.set $p_r (i32.add (local.get $arr) (i32.shl (local.get $right) (i32.const 5))))
            (local.set $err_cand (f64.load $m0 (i32.add (local.get $p_r) (i32.const 24))))
            (if (f64.gt (local.get $err_cand) (local.get $err_best))
              (then
                (local.set $largest (local.get $right))
              )
            )
          )
        )

        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.eq (local.get $largest) (local.get $idx)))

        ;; Swap 32-byte QuadInterval structs via two 16-byte SIMD loads/stores
        (local.set $p_idx (i32.add (local.get $arr) (i32.shl (local.get $idx) (i32.const 5))))
        (local.set $p_best (i32.add (local.get $arr) (i32.shl (local.get $largest) (i32.const 5))))

        (local.set $tmp (v128.load $m0 (local.get $p_idx)))
        (v128.store $m0 (local.get $p_idx) (v128.load $m0 (local.get $p_best)))
        (v128.store $m0 (local.get $p_best) (local.get $tmp))

        (local.set $tmp (v128.load $m0 (i32.add (local.get $p_idx) (i32.const 16))))
        (v128.store $m0 (i32.add (local.get $p_idx) (i32.const 16)) (v128.load $m0 (i32.add (local.get $p_best) (i32.const 16))))
        (v128.store $m0 (i32.add (local.get $p_best) (i32.const 16)) (local.get $tmp))

        (local.set $idx (local.get $largest))
        (br $lp)
      )
    )
  )
)

(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted Numerov node counter & turning-point finder over transformed radial grid u[0..n-1].
  ;; Returns (node_count << 16) | turning_point_idx.
  (func (export "ks_count_nodes_hinted")
    (param $u_ptr i32) (param $k2_ptr i32) (param $n i32) (result i32)
    (local $i i32)
    (local $nodes i32)
    (local $tp i32)
    (local $prev f64)
    (local $cur f64)
    (local $k_prev f64)
    (local $k_cur f64)

    (local.set $nodes (i32.const 0))
    (local.set $tp (i32.sub (local.get $n) (i32.const 10)))
    (local.set $prev (f64.load $m0 (i32.add (local.get $u_ptr) (i32.const 8))))
    (local.set $k_prev (f64.load $m0 (i32.add (local.get $k2_ptr) (i32.const 8))))
    (local.set $i (i32.const 2))

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $cur (f64.load $m0 (i32.add (local.get $u_ptr) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $k_cur (f64.load $m0 (i32.add (local.get $k2_ptr) (i32.shl (local.get $i) (i32.const 3)))))

        ;; Sign flip in u[i] is relatively rare (only n - l - 1 times across 512 points)
        (@metadata.code.branch_hint "\00")
        (if (f64.lt (f64.mul (local.get $prev) (local.get $cur)) (f64.const 0.0))
          (then (local.set $nodes (i32.add (local.get $nodes) (i32.const 1))))
        )

        ;; Outermost classical turning point where k2 crosses from <= 0 to > 0
        (@metadata.code.branch_hint "\00")
        (if (i32.and (f64.le (local.get $k_prev) (f64.const 0.0)) (f64.gt (local.get $k_cur) (f64.const 0.0)))
          (then (local.set $tp (local.get $i)))
        )

        (if (f64.ne (local.get $cur) (f64.const 0.0))
          (then (local.set $prev (local.get $cur)))
        )
        (local.set $k_prev (local.get $k_cur))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.or (i32.shl (local.get $nodes) (i32.const 16)) (local.get $tp))
  )
)

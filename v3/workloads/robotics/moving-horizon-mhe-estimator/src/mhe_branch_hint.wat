(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted active-set bound & Coulomb friction-cone violation detector
  ;; across the MHE sliding window. Most interior steps remain within bounds.
  (func (export "mhe_check_bounds_hint")
    (param $w_ptr i32) (param $win i32) (param $stance_ptr i32)
    (param $mu f64) (param $d_min f64) (param $d_max f64) (param $mask_ptr i32)
    (result i32)
    (local $k i32)
    (local $base i32)
    (local $dz f64)
    (local $fx f64)
    (local $fz f64)
    (local $st i32)
    (local $m i32)
    (local $hits i32)
    (local.set $k (i32.const 0))
    (local.set $hits (i32.const 0))
    (loop $L
      (if (i32.lt_s (local.get $k) (local.get $win))
        (then
          ;; Each node has 8 f64s = 64 bytes; dz is index 5, fx=6, fz=7
          (local.set $base (i32.add (local.get $w_ptr) (i32.shl (local.get $k) (i32.const 6))))
          (local.set $dz (f64.load $m0 (i32.add (local.get $base) (i32.const 40))))
          (local.set $fx (f64.load $m0 (i32.add (local.get $base) (i32.const 48))))
          (local.set $fz (f64.load $m0 (i32.add (local.get $base) (i32.const 56))))
          (local.set $st (i32.load $m0 (i32.add (local.get $stance_ptr) (i32.shl (local.get $k) (i32.const 2)))))
          (local.set $m (i32.const 0))

          ;; bit 0: dz < d_min; bit 1: dz > d_max
          (@metadata.code.branch_hint "\00")
          (if (f64.lt (local.get $dz) (local.get $d_min))
            (then (local.set $m (i32.or (local.get $m) (i32.const 1))))
          )
          (@metadata.code.branch_hint "\00")
          (if (f64.gt (local.get $dz) (local.get $d_max))
            (then (local.set $m (i32.or (local.get $m) (i32.const 2))))
          )

          ;; Stance contact bounds: fz >= 0 and |fx| <= mu * fz
          (@metadata.code.branch_hint "\01")
          (if (local.get $st)
            (then
              (@metadata.code.branch_hint "\00")
              (if (f64.lt (local.get $fz) (f64.const 0.0))
                (then (local.set $m (i32.or (local.get $m) (i32.const 4))))
              )
              (@metadata.code.branch_hint "\00")
              (if (f64.gt (f64.abs (local.get $fx)) (f64.mul (local.get $mu) (local.get $fz)))
                (then (local.set $m (i32.or (local.get $m) (i32.const 8))))
              )
            )
            (else
              ;; Flight phase: force must clamp to 0
              (local.set $m (i32.or (local.get $m) (i32.const 16)))
            )
          )

          (i32.store $m0 (i32.add (local.get $mask_ptr) (i32.shl (local.get $k) (i32.const 2))) (local.get $m))
          (@metadata.code.branch_hint "\00")
          (if (i32.ne (local.get $m) (i32.const 0))
            (then (local.set $hits (i32.add (local.get $hits) (i32.const 1))))
          )
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $hits)
  )

  ;; Branch-hinted Armijo line-search sufficient decrease metric
  (func (export "mhe_armijo_ratio_hint")
    (param $c_new f64) (param $c_old f64) (param $gd f64) (param $alpha f64)
    (result f64)
    (local $pred f64)
    (local.set $pred (f64.neg (f64.mul (local.get $alpha) (local.get $gd))))
    (@metadata.code.branch_hint "\00")
    (if (f64.le (local.get $pred) (f64.const 1e-12))
      (then
        (@metadata.code.branch_hint "\01")
        (if (f64.lt (local.get $c_new) (local.get $c_old))
          (then (return (f64.const 1.0)))
        )
        (return (f64.const -1.0))
      )
    )
    (f64.div (f64.sub (local.get $c_old) (local.get $c_new)) (local.get $pred))
  )
)

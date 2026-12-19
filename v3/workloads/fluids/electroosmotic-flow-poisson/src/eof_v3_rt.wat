(module
  ;; Memory64 EDL potential & ion-history arena + tail-call relaxation + branch-hinting
  (memory $edl64 i64 4 256)

  (global $edl_count (mut i64) (i64.const 0))

  (func (export "eof64_reset")
    (memory.fill $edl64 (i64.const 0) (i32.const 0) (i64.const 65536))
    (global.set $edl_count (i64.const 0))
  )

  (func (export "eof64_store_psi") (param $idx i64) (param $val f64)
    (local $addr i64)
    (local.set $addr (i64.shl (local.get $idx) (i64.const 3)))
    ;; Fast path: valid index within initial 64 KiB page
    (@metadata.code.branch_hint "\01")
    (if (i64.lt_u (local.get $addr) (i64.const 65528))
      (then
        (f64.store $edl64 (local.get $addr) (local.get $val))
      )
    )
  )

  (func (export "eof64_load_psi") (param $idx i64) (result f64)
    (local $addr i64)
    (local.set $addr (i64.shl (local.get $idx) (i64.const 3)))
    (@metadata.code.branch_hint "\01")
    (if (result f64) (i64.lt_u (local.get $addr) (i64.const 65528))
      (then (f64.load $edl64 (local.get $addr)))
      (else (f64.const 0.0))
    )
  )

  ;; Tail-recursive Chebyshev relaxation pass over Memory64 EDL snapshot
  (func $cheb_relax_rec (param $i i64) (param $n i64) (param $kappa2 f64) (param $acc f64) (result f64)
    (local $psi f64)
    (local $clamped f64)
    (local $next_acc f64)
    (@metadata.code.branch_hint "\00")
    (if (i64.ge_s (local.get $i) (local.get $n))
      (then (return (local.get $acc)))
    )
    (local.set $psi (f64.load $edl64 (i64.shl (local.get $i) (i64.const 3))))
    ;; Clamp extreme zeta potential spikes (rare -> branch hint 0)
    (@metadata.code.branch_hint "\00")
    (if (result f64) (f64.gt (f64.abs (local.get $psi)) (f64.const 6.0))
      (then (f64.copysign (f64.const 6.0) (local.get $psi)))
      (else (local.get $psi))
    )
    (local.set $clamped)
    (f64.store $edl64 (i64.shl (local.get $i) (i64.const 3)) (local.get $clamped))
    ;; Accumulate Debye-Huckel electrostatic energy ~ 0.5 * kappa^2 * psi^2
    (local.set $next_acc
      (f64.add (local.get $acc)
        (f64.mul (f64.const 0.5)
          (f64.mul (local.get $kappa2) (f64.mul (local.get $clamped) (local.get $clamped))))))
    (return_call $cheb_relax_rec
      (i64.add (local.get $i) (i64.const 1))
      (local.get $n)
      (local.get $kappa2)
      (local.get $next_acc))
  )

  (func (export "eof64_debye_energy") (param $n i64) (param $kappa2 f64) (result f64)
    (return_call $cheb_relax_rec (i64.const 0) (local.get $n) (local.get $kappa2) (f64.const 0.0))
  )
)

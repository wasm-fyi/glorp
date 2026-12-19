(module
  ;; Wasm 3.0 branch-hinting (@metadata.code.branch_hint) chirp-z helper
  (import "env" "memory" (memory $m0 1))

  ;; Quantize & check Parseval residual norm with branch-hinted hot-path fast check
  (func (export "czt_hinted_energy_q") (param $re_ptr i32) (param $im_ptr i32) (param $n i32) (result i64)
    (local $i i32)
    (local $acc f64)
    (local $vr f32)
    (local $vi f32)
    (local $e f64)
    (local $p_re i32)
    (local $p_im i32)

    (local.set $acc (f64.const 0.0))
    (local.set $i (i32.const 0))
    (local.set $p_re (local.get $re_ptr))
    (local.set $p_im (local.get $im_ptr))

    (block $done
      (loop $lp
        (local.set $vr (f32.load $m0 (local.get $p_re)))
        (local.set $vi (f32.load $m0 (local.get $p_im)))
        (local.set $e
          (f64.add
            (f64.mul (f64.promote_f32 (local.get $vr)) (f64.promote_f32 (local.get $vr)))
            (f64.mul (f64.promote_f32 (local.get $vi)) (f64.promote_f32 (local.get $vi)))))
        ;; Hint: finite non-negative energy is the overwhelmingly likely hot path
        (f64.lt (local.get $e) (f64.const 1e18))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $acc (f64.add (local.get $acc) (local.get $e)))
          )
        )
        (local.set $p_re (i32.add (local.get $p_re) (i32.const 4)))
        (local.set $p_im (i32.add (local.get $p_im) (i32.const 4)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $n))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )
    (i64.trunc_f64_s (f64.mul (local.get $acc) (f64.const 1000.0)))
  )
)

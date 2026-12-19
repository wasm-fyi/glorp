(module
  ;; Wasm 3.0 branch-hinting (@metadata.code.branch_hint) spot-diagram RMS accumulator
  (import "env" "memory" (memory $m0 1))

  ;; Accumulates quantized RMS spot squared distance over valid rays using branch hints
  (func (export "optics_hinted_spot_rms_q") (param $dx_ptr i32) (param $dy_ptr i32) (param $valid_ptr i32) (param $n i32) (result i64)
    (local $i i32)
    (local $acc f64)
    (local $cnt i32)
    (local $vx f64)
    (local $vy f64)
    (local $px i32)
    (local $py i32)
    (local $pv i32)

    (local.set $acc (f64.const 0.0))
    (local.set $cnt (i32.const 0))
    (local.set $i (i32.const 0))
    (local.set $px (local.get $dx_ptr))
    (local.set $py (local.get $dy_ptr))
    (local.set $pv (local.get $valid_ptr))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (i32.ne (i32.load (local.get $pv)) (i32.const 0))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $vx (f64.load (local.get $px)))
            (local.set $vy (f64.load (local.get $py)))
            (local.set $acc
              (f64.add (local.get $acc)
                (f64.add
                  (f64.mul (local.get $vx) (local.get $vx))
                  (f64.mul (local.get $vy) (local.get $vy)))))
            (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
          )
        )
        (local.set $px (i32.add (local.get $px) (i32.const 8)))
        (local.set $py (i32.add (local.get $py) (i32.const 8)))
        (local.set $pv (i32.add (local.get $pv) (i32.const 4)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $n))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )
    (if (result i64) (i32.eq (local.get $cnt) (i32.const 0))
      (then (i64.const 0))
      (else
        (i64.trunc_f64_s
          (f64.mul
            (f64.sqrt (f64.div (local.get $acc) (f64.convert_i32_s (local.get $cnt))))
            (f64.const 1000000.0)))
      )
    )
  )
)

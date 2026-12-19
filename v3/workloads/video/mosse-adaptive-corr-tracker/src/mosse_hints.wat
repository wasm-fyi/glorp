(module
  ;; Wasm 3.0 branch-hinting (@metadata.code.branch_hint) 64x64 MOSSE correlation peak & PSR scanner
  (import "env" "memory" (memory $m0 1))

  ;; Scans 4096 real response samples for peak index, then computes sidelobe mean/variance
  ;; excluding the 11x11 peak lobe. Returns (psr_x1000 << 16) | peak_idx.
  (func (export "mosse_scan_peak_psr_hinted") (param $resp_ptr i32) (result i32)
    (local $i i32)
    (local $n i32)
    (local $v f32)
    (local $peak f32)
    (local $peak_idx i32)
    (local $px i32)
    (local $py i32)
    (local $x i32)
    (local $y i32)
    (local $dx i32)
    (local $dy i32)
    (local $sum f64)
    (local $sq f64)
    (local $cnt i32)
    (local $mean f64)
    (local $var f64)
    (local $psr f64)
    (local $psr_q i32)

    (local.set $n (i32.const 4096))
    (local.set $peak (f32.const -1e9))
    (local.set $peak_idx (i32.const 0))
    (local.set $i (i32.const 0))

    (block $done_peak
      (loop $lp_peak
        (local.set $v (f32.load $m0 (i32.add (local.get $resp_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        ;; Peak replacement happens rarely during linear scan -> branch hint false
        (f32.gt (local.get $v) (local.get $peak))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $peak (local.get $v))
            (local.set $peak_idx (local.get $i))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $n))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_peak)
      )
    )

    (local.set $py (i32.shr_u (local.get $peak_idx) (i32.const 6)))
    (local.set $px (i32.and (local.get $peak_idx) (i32.const 63)))

    (local.set $sum (f64.const 0.0))
    (local.set $sq (f64.const 0.0))
    (local.set $cnt (i32.const 0))
    (local.set $i (i32.const 0))

    (block $done_sl
      (loop $lp_sl
        (local.set $y (i32.shr_u (local.get $i) (i32.const 6)))
        (local.set $x (i32.and (local.get $i) (i32.const 63)))
        (local.set $dx (i32.sub (local.get $x) (local.get $px)))
        (if (i32.lt_s (local.get $dx) (i32.const 0)) (then (local.set $dx (i32.sub (i32.const 0) (local.get $dx)))))
        (local.set $dy (i32.sub (local.get $y) (local.get $py)))
        (if (i32.lt_s (local.get $dy) (i32.const 0)) (then (local.set $dy (i32.sub (i32.const 0) (local.get $dy)))))

        ;; 97% of 64x64 pixels lie in the sidelobe (outside 11x11 peak lobe) -> branch hint true
        (i32.or (i32.gt_s (local.get $dx) (i32.const 5)) (i32.gt_s (local.get $dy) (i32.const 5)))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $v (f32.load $m0 (i32.add (local.get $resp_ptr) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $sum (f64.add (local.get $sum) (f64.promote_f32 (local.get $v))))
            (local.set $sq (f64.add (local.get $sq) (f64.mul (f64.promote_f32 (local.get $v)) (f64.promote_f32 (local.get $v)))))
            (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (local.get $n))
        (@metadata.code.branch_hint "\01")
        (br_if $lp_sl)
      )
    )

    (local.set $mean (f64.div (local.get $sum) (f64.convert_i32_s (local.get $cnt))))
    (local.set $var
      (f64.max (f64.const 1e-10)
        (f64.sub (f64.div (local.get $sq) (f64.convert_i32_s (local.get $cnt)))
                 (f64.mul (local.get $mean) (local.get $mean)))))
    (local.set $psr
      (f64.div (f64.sub (f64.promote_f32 (local.get $peak)) (local.get $mean))
               (f64.sqrt (local.get $var))))
    (local.set $psr_q (i32.trunc_sat_f64_s (f64.mul (local.get $psr) (f64.const 1000.0))))
    (if (i32.lt_s (local.get $psr_q) (i32.const 0)) (then (local.set $psr_q (i32.const 0))))
    (if (i32.gt_s (local.get $psr_q) (i32.const 32767)) (then (local.set $psr_q (i32.const 32767))))
    (i32.or (i32.shl (local.get $psr_q) (i32.const 16)) (local.get $peak_idx))
  )
)

(module
  (import "env" "memory" (memory $mem0 i64 1))
  ;; Secondary memory64 wavetable bank ($wt_mem) holding 4 x 2048-sample f32 tables
  (memory $wt_mem i64 2)

  (func (export "interp_mm_reset")
    (memory.fill $wt_mem (i64.const 0) (i32.const 0) (i64.const 32768))
  )

  (func (export "interp_mm_write_f32") (param $table_idx i32) (param $sample_idx i32) (param $val f32)
    (local $addr i64)
    (local.set $addr
      (i64.shl
        (i64.add
          (i64.mul (i64.extend_i32_s (local.get $table_idx)) (i64.const 2048))
          (i64.extend_i32_s (local.get $sample_idx))
        )
        (i64.const 2)
      )
    )
    (f32.store $wt_mem (local.get $addr) (local.get $val))
  )

  ;; Branch-hinted boundary-wrap check + 4-tap Catmull-Rom Horner evaluation in secondary memory
  (func (export "interp_mm_read_catmull_rom")
    (param $table_idx i32) (param $phase f32) (param $len i32) (result f32)
    (local $idx i32)
    (local $t f32)
    (local $im1 i32)
    (local $i1 i32)
    (local $i2 i32)
    (local $base i64)
    (local $sm1 f32)
    (local $s0 f32)
    (local $s1 f32)
    (local $s2 f32)
    (local $c0 f32)
    (local $c1 f32)
    (local $c2 f32)
    (local $c3 f32)

    (local.set $idx (i32.trunc_f32_s (f32.floor (local.get $phase))))
    (local.set $t (f32.sub (local.get $phase) (f32.convert_i32_s (local.get $idx))))

    ;; Fast interior path (likely) vs boundary wrap check
    (@metadata.code.branch_hint "\01")
    (if (i32.and
          (i32.ge_s (local.get $idx) (i32.const 1))
          (i32.lt_s (local.get $idx) (i32.sub (local.get $len) (i32.const 2))))
      (then
        (local.set $im1 (i32.sub (local.get $idx) (i32.const 1)))
        (local.set $i1 (i32.add (local.get $idx) (i32.const 1)))
        (local.set $i2 (i32.add (local.get $idx) (i32.const 2)))
      )
      (else
        (local.set $idx (i32.rem_u (i32.add (local.get $idx) (local.get $len)) (local.get $len)))
        (local.set $im1 (i32.rem_u (i32.add (i32.sub (local.get $idx) (i32.const 1)) (local.get $len)) (local.get $len)))
        (local.set $i1 (i32.rem_u (i32.add (local.get $idx) (i32.const 1)) (local.get $len)))
        (local.set $i2 (i32.rem_u (i32.add (local.get $idx) (i32.const 2)) (local.get $len)))
      )
    )

    (local.set $base (i64.mul (i64.extend_i32_s (local.get $table_idx)) (i64.const 8192)))
    (local.set $sm1 (f32.load $wt_mem (i64.add (local.get $base) (i64.shl (i64.extend_i32_s (local.get $im1)) (i64.const 2)))))
    (local.set $s0  (f32.load $wt_mem (i64.add (local.get $base) (i64.shl (i64.extend_i32_s (local.get $idx)) (i64.const 2)))))
    (local.set $s1  (f32.load $wt_mem (i64.add (local.get $base) (i64.shl (i64.extend_i32_s (local.get $i1))  (i64.const 2)))))
    (local.set $s2  (f32.load $wt_mem (i64.add (local.get $base) (i64.shl (i64.extend_i32_s (local.get $i2))  (i64.const 2)))))

    ;; Catmull-Rom polynomial coefficients:
    ;; c3 = -0.5*sm1 + 1.5*s0 - 1.5*s1 + 0.5*s2
    ;; c2 = sm1 - 2.5*s0 + 2.0*s1 - 0.5*s2
    ;; c1 = -0.5*sm1 + 0.5*s1
    ;; c0 = s0
    (local.set $c3
      (f32.add
        (f32.mul (f32.const 0.5) (f32.sub (local.get $s2) (local.get $sm1)))
        (f32.mul (f32.const 1.5) (f32.sub (local.get $s0) (local.get $s1)))
      )
    )
    (local.set $c2
      (f32.sub
        (f32.add (local.get $sm1) (f32.mul (f32.const 2.0) (local.get $s1)))
        (f32.add (f32.mul (f32.const 2.5) (local.get $s0)) (f32.mul (f32.const 0.5) (local.get $s2)))
      )
    )
    (local.set $c1 (f32.mul (f32.const 0.5) (f32.sub (local.get $s1) (local.get $sm1))))
    (local.set $c0 (local.get $s0))

    ;; Horner evaluation: ((c3 * t + c2) * t + c1) * t + c0
    (f32.add
      (f32.mul
        (f32.add
          (f32.mul
            (f32.add (f32.mul (local.get $c3) (local.get $t)) (local.get $c2))
            (local.get $t)
          )
          (local.get $c1)
        )
        (local.get $t)
      )
      (local.get $c0)
    )
  )
)

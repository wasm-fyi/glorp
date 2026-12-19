(module
  ;; ==========================================================================
  ;; Secondary Memory64 Arena (Memory 1 after wasm-merge)
  ;; Stores numerical soot-foil peak pressures, peak triple-point vorticity,
  ;; and per-step Chapman-Jouguet shock-front telemetry independently of the
  ;; primary hydrodynamic grid in Memory 0.
  ;; ==========================================================================

  (memory $foil_mem i64 8) ;; 512 KiB dedicated 64-bit telemetry memory

  ;; Layout in $foil_mem:
  ;;   0x00000: peak_pressure[NX * NY]  (f32)
  ;;   0x10000: peak_vorticity[NX * NY] (f32)
  ;;   0x20000: step_telemetry[NSTEPS * 4] (dt, frontX, peakP, burnedMass)

  (func (export "foil_reset") (param $nx i32) (param $ny i32)
    (local $n i64)
    (local.set $n (i64.shl (i64.mul (i64.extend_i32_u (local.get $nx)) (i64.extend_i32_u (local.get $ny))) (i64.const 2)))
    (memory.fill $foil_mem (i64.const 0x00000) (i32.const 0) (local.get $n))
    (memory.fill $foil_mem (i64.const 0x10000) (i32.const 0) (local.get $n))
    (memory.fill $foil_mem (i64.const 0x20000) (i32.const 0) (i64.const 4096))
  )

  (func (export "foil_record_cell") (param $idx i32) (param $p f32) (param $vort f32)
    (local $off i64)
    (local $cur f32)
    (local.set $off (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2)))

    (local.set $cur (f32.load $foil_mem (i64.add (i64.const 0x00000) (local.get $off))))
    (if (f32.gt (local.get $p) (local.get $cur))
      (then
        (f32.store $foil_mem (i64.add (i64.const 0x00000) (local.get $off)) (local.get $p))
      )
    )

    (local.set $cur (f32.load $foil_mem (i64.add (i64.const 0x10000) (local.get $off))))
    (if (f32.gt (local.get $vort) (local.get $cur))
      (then
        (f32.store $foil_mem (i64.add (i64.const 0x10000) (local.get $off)) (local.get $vort))
      )
    )
  )

  (func (export "foil_record_step")
    (param $step i32) (param $dt f32) (param $front_x f32) (param $peak_p f32) (param $burned f32)
    (local $off i64)
    (local.set $off (i64.add (i64.const 0x20000) (i64.shl (i64.extend_i32_u (local.get $step)) (i64.const 4))))
    (f32.store $foil_mem (local.get $off) (local.get $dt))
    (f32.store $foil_mem (i64.add (local.get $off) (i64.const 4)) (local.get $front_x))
    (f32.store $foil_mem (i64.add (local.get $off) (i64.const 8)) (local.get $peak_p))
    (f32.store $foil_mem (i64.add (local.get $off) (i64.const 12)) (local.get $burned))
  )

  (func (export "foil_digest") (param $nx i32) (param $ny i32) (param $nsteps i32) (result i64)
    (local $total i64)
    (local $i i64)
    (local $off i64)
    (local $h i64)
    (local $qp i32)
    (local $qv i32)

    (local.set $h (i64.const 14695981039346656037))
    (local.set $total (i64.mul (i64.extend_i32_u (local.get $nx)) (i64.extend_i32_u (local.get $ny))))

    (local.set $i (i64.const 0))
    (loop $l_cells
      (local.set $off (i64.shl (local.get $i) (i64.const 2)))
      (local.set $qp
        (i32.trunc_sat_f32_s
          (f32.mul (f32.load $foil_mem (i64.add (i64.const 0x00000) (local.get $off))) (f32.const 500.0))))
      (local.set $qv
        (i32.trunc_sat_f32_s
          (f32.mul (f32.load $foil_mem (i64.add (i64.const 0x10000) (local.get $off))) (f32.const 100.0))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $qp))) (i64.const 1099511628211)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $qv))) (i64.const 1099511628211)))
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $l_cells (i64.lt_u (local.get $i) (local.get $total)))
    )

    (local.set $total (i64.extend_i32_u (local.get $nsteps)))
    (local.set $i (i64.const 0))
    (loop $l_steps
      (local.set $off (i64.add (i64.const 0x20000) (i64.shl (local.get $i) (i64.const 4))))
      (local.set $qp
        (i32.trunc_sat_f32_s
          (f32.mul (f32.load $foil_mem (i64.add (local.get $off) (i64.const 4))) (f32.const 1000.0))))
      (local.set $qv
        (i32.trunc_sat_f32_s
          (f32.mul (f32.load $foil_mem (i64.add (local.get $off) (i64.const 12))) (f32.const 1000.0))))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $qp))) (i64.const 1099511628211)))
      (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $qv))) (i64.const 1099511628211)))
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $l_steps (i64.lt_u (local.get $i) (local.get $total)))
    )

    (local.get $h)
  )
)

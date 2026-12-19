(module
  ;; Wasm 3.0 memory64 + extended-const + branch-hinting 2x2 tensor solver
  (import "env" "memory" (memory $m0 i64 1))

  ;; Extended-const fixed regularization floor (scaled integer tag for telemetry)
  (global $REG_TAG i64 (i64.add (i64.mul (i64.const 1024) (i64.const 64)) (i64.const 7)))

  ;; Solves 2x2 linear flow update:
  ;;   [gxx + reg, gxy] [du] = [hx]
  ;;   [gxy, gyy + reg] [dv]   [hy]
  ;; Hint: non-singular well-conditioned determinant is the common hot path (\01).
  (func (export "fb_solve_2x2_hinted")
    (param $gxx f32)
    (param $gxy f32)
    (param $gyy f32)
    (param $hx f32)
    (param $hy f32)
    (param $du_ptr i64)
    (param $dv_ptr i64)
    (result i32)
    (local $reg f32)
    (local $a f32)
    (local $b f32)
    (local $det f32)
    (local $inv_det f32)

    (local.set $reg (f32.const 1.0e-3))
    (local.set $a (f32.add (local.get $gxx) (local.get $reg)))
    (local.set $b (f32.add (local.get $gyy) (local.get $reg)))
    (local.set $det
      (f32.sub
        (f32.mul (local.get $a) (local.get $b))
        (f32.mul (local.get $gxy) (local.get $gxy))))

    (f32.gt (local.get $det) (f32.const 1.0e-5))
    (@metadata.code.branch_hint "\01")
    (if (result i32)
      (then
        (local.set $inv_det (f32.div (f32.const 1.0) (local.get $det)))
        (f32.store $m0 (local.get $du_ptr)
          (f32.mul
            (f32.sub (f32.mul (local.get $b) (local.get $hx)) (f32.mul (local.get $gxy) (local.get $hy)))
            (local.get $inv_det)))
        (f32.store $m0 (local.get $dv_ptr)
          (f32.mul
            (f32.sub (f32.mul (local.get $a) (local.get $hy)) (f32.mul (local.get $gxy) (local.get $hx)))
            (local.get $inv_det)))
        (i32.const 1)
      )
      (else
        (f32.store $m0 (local.get $du_ptr) (f32.const 0.0))
        (f32.store $m0 (local.get $dv_ptr) (f32.const 0.0))
        (i32.const 0)
      )
    )
  )

  (func (export "fb_reg_tag") (result i64)
    (global.get $REG_TAG)
  )
)

(module
  (import "env" "cosserat_solve_substep_c" (func $solve_substep (param i32 f64 i32) (result i32)))

  (tag $rod_overstretch (param i32))

  (func (export "rod_throw_overstretch") (param $code i32)
    (local.get $code)
    (throw $rod_overstretch)
  )

  ;; Branch-hinted fast-path obstacle/bounding check:
  ;; returns 0 if sphere collision can be skipped (common case), 1 if contact solver needed.
  (func (export "rod_hint_sphere_cull")
    (param $dx f64) (param $dy f64) (param $dz f64) (param $r_limit f64)
    (result i32)
    (local $d2 f64)
    (local.set $d2
      (f64.add
        (f64.mul (local.get $dx) (local.get $dx))
        (f64.add
          (f64.mul (local.get $dy) (local.get $dy))
          (f64.mul (local.get $dz) (local.get $dz)))))
    (@metadata.code.branch_hint "\01")
    (if (f64.ge (local.get $d2) (f64.mul (local.get $r_limit) (local.get $r_limit)))
      (then (return (i32.const 0)))
    )
    (i32.const 1)
  )

  ;; Executes XPBD Cosserat rod substep inside Wasm 3.0 try_table exception guard:
  ;; if extreme overstretch throws $rod_overstretch, catches it and retries with 2x substeps.
  (func (export "rod_try_substep")
    (param $rod_ptr i32) (param $dt f64) (param $iters i32)
    (result i32)
    (local $err i32)
    (local.set $err
      (block $on_stretch (result i32)
        (try_table (catch $rod_overstretch $on_stretch)
          (return (call $solve_substep (local.get $rod_ptr) (local.get $dt) (local.get $iters)))
        )
        (return (i32.const 0))
      )
    )
    ;; Caught overstretch: split into two half-dt substeps
    (drop (call $solve_substep (local.get $rod_ptr) (f64.mul (local.get $dt) (f64.const 0.5)) (local.get $iters)))
    (drop (call $solve_substep (local.get $rod_ptr) (f64.mul (local.get $dt) (f64.const 0.5)) (local.get $iters)))
    (local.get $err)
  )
)

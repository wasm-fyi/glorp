(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) for degenerate ray direction guard
  (import "env" "memory" (memory $m0 1))
  (import "env" "nerf_eval_ray_kernel"
    (func $c_eval_ray (param i32 i32 i32 i32) (result i32)))

  (tag $bad_ray_exn (param i32))

  (func (export "nerf_throw_bad_ray") (param $ray_idx i32)
    (local.get $ray_idx)
    (throw $bad_ray_exn)
  )

  (func (export "nerf_run_checked_ray")
    (param $ray_idx i32) (param $mlp_ptr i32) (param $ray_ptr i32) (param $out_rgba_ptr i32)
    (result i32)
    (local $err_ray i32)
    (local.set $err_ray
      (block $on_bad (result i32)
        (try_table (catch $bad_ray_exn $on_bad)
          (return (call $c_eval_ray
            (local.get $ray_idx) (local.get $mlp_ptr) (local.get $ray_ptr) (local.get $out_rgba_ptr)))
        )
        (return (i32.const 0))
      )
    )
    ;; Recovery: write fallback background RGBA = (0.05, 0.05, 0.08, 0.0) and return negative diagnostic code
    (f32.store $m0 (local.get $out_rgba_ptr) (f32.const 0.05))
    (f32.store $m0 (i32.add (local.get $out_rgba_ptr) (i32.const 4)) (f32.const 0.05))
    (f32.store $m0 (i32.add (local.get $out_rgba_ptr) (i32.const 8)) (f32.const 0.08))
    (f32.store $m0 (i32.add (local.get $out_rgba_ptr) (i32.const 12)) (f32.const 0.0))
    (i32.sub (i32.const -1) (local.get $err_ray))
  )
)

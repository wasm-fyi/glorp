(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) + Branch Hinting
  ;; for Kernighan-Lin / FM pass stagnation early exit and dispatch.

  (import "env" "bisect_run_pass_cpp" (func $cpp_run_pass (param i32 i32) (result i32)))

  (tag $bisect_stagnant (param i32))

  (func (export "bisect_throw_stagnant") (param $cut i32)
    (local.get $cut)
    (throw $bisect_stagnant)
  )

  (func (export "bisect_try_passes") (param $ctx i32) (param $max_passes i32) (result i32)
    (local $p i32)
    (local $res i32)
    (local $last_cut i32)
    (local.set $p (i32.const 0))
    (local.set $last_cut (i32.const 0))

    (block $done
      (local.set $last_cut
        (block $on_stagnant (result i32)
          (loop $pass_loop
            (i32.ge_u (local.get $p) (local.get $max_passes))
            (@metadata.code.branch_hint "\00")
            (br_if $done)
            (try_table (catch $bisect_stagnant $on_stagnant)
              (local.set $res (call $cpp_run_pass (local.get $ctx) (local.get $p)))
            )
            (local.set $last_cut (local.get $res))
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (i32.ge_s (local.get $res) (i32.const 0))
            (@metadata.code.branch_hint "\01")
            (br_if $pass_loop)
          )
          (local.get $last_cut)
        )
      )
    )
    (local.get $last_cut)
  )
)

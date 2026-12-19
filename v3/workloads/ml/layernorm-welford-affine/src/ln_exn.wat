(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) for LayerNorm invalid/NaN row guard
  (import "env" "memory" (memory $m0 1))
  (import "env" "ln_kernel_welford_row"
    (func $c_welford_row (param i32 i32 i32 i32 i32 i32 f32) (result i32)))

  (tag $bad_row_exn (param i32))

  (func (export "ln_throw_bad_row") (param $row_idx i32)
    (local.get $row_idx)
    (throw $bad_row_exn)
  )

  (func (export "ln_run_checked_row")
    (param $row_idx i32) (param $x i32) (param $y i32)
    (param $gamma i32) (param $beta i32) (param $dim i32) (param $eps f32)
    (result i32)
    (local $err_row i32)
    (local.set $err_row
      (block $on_bad (result i32)
        (try_table (catch $bad_row_exn $on_bad)
          (return (call $c_welford_row
            (local.get $row_idx) (local.get $x) (local.get $y)
            (local.get $gamma) (local.get $beta) (local.get $dim) (local.get $eps)))
        )
        (return (i32.const 0))
      )
    )
    ;; Recovery: zero output row on caught exception and return negative diagnostic code
    (memory.fill $m0 (local.get $y) (i32.const 0) (i32.mul (local.get $dim) (i32.const 4)))
    (i32.sub (i32.const -1) (local.get $err_row))
  )
)

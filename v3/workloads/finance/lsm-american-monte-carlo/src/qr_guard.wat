(module
  ;; ==========================================================================
  ;; Wasm 3.0 Exception-Handling Guard for Longstaff-Schwartz Householder QR.
  ;;
  ;; When a Bermudan regression step encounters a rank-deficient or near-singular
  ;; Householder column pivot (e.g. sparse ITM paths on early exercise dates),
  ;; `cpp_qr_factor_step` invokes `wat_throw_singular(col)` which throws a typed
  ;; Wasm 3.0 exception `(tag $singular_pivot (param i32))`.
  ;; `wat_guarded_qr_solve` catches `$singular_pivot` via `try_table` and
  ;; transitions cleanly into Tikhonov Ridge regression (`cpp_ridge_fallback`).
  ;; ==========================================================================

  (import "env" "cpp_qr_factor_step" (func $cpp_qr_factor_step (param i32 i32) (result i32)))
  (import "env" "cpp_ridge_fallback" (func $cpp_ridge_fallback (param i32 i32 i32) (result i32)))

  (tag $singular_pivot (param i32))

  (func (export "wat_throw_singular") (param $col i32)
    (throw $singular_pivot (local.get $col))
  )

  ;; Returns 0 if Householder QR succeeded directly, or 1 if `$singular_pivot` was
  ;; thrown and handled by Tikhonov Ridge fallback.
  (func (export "wat_guarded_qr_solve") (param $n_itm i32) (param $n_basis i32) (result i32)
    (local $failed_col i32)
    (block $on_singular (result i32)
      (try_table (result i32) (catch $singular_pivot $on_singular)
        (call $cpp_qr_factor_step (local.get $n_itm) (local.get $n_basis))
      )
      ;; Normal completion without exception -> return 0
      (drop)
      (return (i32.const 0))
    )
    ;; Caught `$singular_pivot(col)` on stack -> invoke Ridge fallback!
    (local.set $failed_col)
    (call $cpp_ridge_fallback (local.get $n_itm) (local.get $n_basis) (local.get $failed_col))
  )
)

(module
  (import "env" "nnls_solve_window_raw" (func $nnls_raw (param i32 f64) (result i32)))

  ;; Wasm 3.0 typed exception thrown when an overlapping spectral Gram matrix is ill-conditioned
  (tag $SingularSpectralGram (param i32 i32))

  (global $fallback_count (mut i32) (i32.const 0))

  (func (export "exn_reset_stats")
    (global.set $fallback_count (i32.const 0))
  )

  (func (export "exn_get_fallbacks") (result i32)
    (global.get $fallback_count)
  )

  (func (export "exn_throw_singular") (param $win_id i32) (param $reason i32)
    (throw $SingularSpectralGram (local.get $win_id) (local.get $reason))
  )

  ;; Guarded NNLS window solver: tries unregularized NNLS (lambda=0), catches SingularSpectralGram
  ;; via Wasm 3.0 try_table, and recovers with Tikhonov ridge-regularized NNLS (lambda=1e-2).
  (func (export "nnls_solve_guarded") (param $win_id i32) (result i32)
    (local $caught_win i32)
    (local $caught_reason i32)
    (local $rc i32)
    (block $on_singular (result i32 i32)
      (try_table (result i32)
        (catch $SingularSpectralGram $on_singular)
        (call $nnls_raw (local.get $win_id) (f64.const 0.0))
      )
      (return)
    )
    (local.set $caught_reason)
    (local.set $caught_win)
    (global.set $fallback_count (i32.add (global.get $fallback_count) (i32.const 1)))
    (call $nnls_raw (local.get $caught_win) (f64.const 0.01))
  )
)

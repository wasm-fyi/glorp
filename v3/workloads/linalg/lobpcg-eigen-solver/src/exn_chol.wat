(module
  (import "env" "memory" (memory $mem0 1))

  ;; Wasm 3.0 exception tag raised when Gram-matrix Cholesky encounters a non-positive pivot
  (tag $exn_non_spd (param i32))

  (global $recovery_count (mut i32) (i32.const 0))

  (func (export "exn_chol_reset")
    (global.set $recovery_count (i32.const 0))
  )

  (func $scan_pivots (param $diag_ptr i32) (param $m i32)
    (local $i i32)
    (local $v f64)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $m)))
        (local.set $v (f64.load $mem0 (i32.add (local.get $diag_ptr) (i32.shl (local.get $i) (i32.const 3)))))
        (if (f64.le (local.get $v) (f64.const 1.0e-14))
          (then
            (throw $exn_non_spd (local.get $i))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Verifies all m diagonal entries of Gram Cholesky factor are strictly positive (> 1e-14).
  ;; Uses Wasm 3.0 try_table + catch_ref + throw_ref; returns 1 if SPD, -1 if caught non-SPD.
  (func (export "exn_chol_verify") (param $diag_ptr i32) (param $m i32) (result i32)
    (local $bad_idx i32)
    (local $ex exnref)
    (block $caught (result i32)
      (try_table (catch $exn_non_spd $caught)
        (block $rethrow (result i32 exnref)
          (try_table (catch_ref $exn_non_spd $rethrow)
            (call $scan_pivots (local.get $diag_ptr) (local.get $m))
            (return (i32.const 1))
          )
          (return (i32.const 1))
        )
        (local.set $ex)
        (local.set $bad_idx)
        (throw_ref (local.get $ex))
      )
      (return (i32.const 1))
    )
    (local.set $bad_idx)
    (global.set $recovery_count (i32.add (global.get $recovery_count) (i32.const 1)))
    (i32.const -1)
  )

  (func (export "exn_chol_recovery_count") (result i32)
    (global.get $recovery_count)
  )
)

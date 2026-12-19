(module
  (import "env" "memory" (memory $mem0 1))

  ;; Wasm 3.0 exception tag for rank-cutoff detection during column-pivoted QR
  (tag $exn_rank_cutoff (param i32 f64)) ;; (step_k, max_col_norm)
  (global $cutoff_digest (mut i32) (i32.const 0x811c9dc5))

  (func (export "rrqr_exn_reset")
    (global.set $cutoff_digest (i32.const 0x811c9dc5))
  )

  (func $check_rank_thresh (param $k i32) (param $col_norm f64) (param $thresh f64)
    (@metadata.code.branch_hint "\00")
    (if (f64.lt (local.get $col_norm) (local.get $thresh))
      (then
        (throw $exn_rank_cutoff (local.get $k) (local.get $col_norm))
      )
    )
  )

  ;; Returns 0 if pivot column norm >= thresh, or -1 if rank cutoff exception caught via try_table
  (func (export "rrqr_check_cutoff_exn") (param $k i32) (param $col_norm f64) (param $thresh f64) (result i32)
    (local $rk i32)
    (local $rn f64)
    (local $ex exnref)
    (block $on_cutoff (result i32 f64)
      (try_table (catch $exn_rank_cutoff $on_cutoff)
        (block $rethrow (result i32 f64 exnref)
          (try_table (catch_ref $exn_rank_cutoff $rethrow)
            (call $check_rank_thresh (local.get $k) (local.get $col_norm) (local.get $thresh))
            (return (i32.const 0))
          )
          (return (i32.const 0))
        )
        (local.set $ex)
        (local.set $rn)
        (local.set $rk)
        (throw_ref (local.get $ex))
      )
      (return (i32.const 0))
    )
    (local.set $rn)
    (local.set $rk)
    (global.set $cutoff_digest
      (i32.mul
        (i32.xor (global.get $cutoff_digest) (i32.add (i32.shl (local.get $rk) (i32.const 7)) (i32.trunc_sat_f64_s (f64.mul (local.get $rn) (f64.const 1e9)))))
        (i32.const 16777619)))
    (i32.const -1)
  )

  ;; Unlikely branch-hinted cancellation check: returns 1 if norm downdate needs exact recomputation
  (func (export "rrqr_needs_recompute") (param $downdated f64) (param $orig f64) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (result i32) (f64.lt (local.get $downdated) (f64.mul (local.get $orig) (f64.const 0.0025)))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  (func (export "rrqr_cutoff_digest") (result i32)
    (global.get $cutoff_digest)
  )
)

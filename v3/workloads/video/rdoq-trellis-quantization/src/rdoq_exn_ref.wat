(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) + Typed Function References (call_ref)
  ;; for RDOQ Trellis Rate-Distortion Kernel Dispatch & Early-Skip / Overflow Recovery.

  (import "env" "rdoq_kernel_intra_c"   (func $c_intra   (param i32 i32 i32 i32) (result i32)))
  (import "env" "rdoq_kernel_inter_c"   (func $c_inter   (param i32 i32 i32 i32) (result i32)))
  (import "env" "rdoq_kernel_chroma_c"  (func $c_chroma  (param i32 i32 i32 i32) (result i32)))
  (import "env" "rdoq_checked_trellis_c"(func $c_trellis (param i32 i32 i32 i32) (result i32)))

  (type $rdoq_rate_fn (func (param i32 i32 i32 i32) (result i32)))

  (table $kernel_tbl 3 (ref null $rdoq_rate_fn))
  (elem (i32.const 0) (ref $rdoq_rate_fn)
    (ref.func $c_intra)
    (ref.func $c_inter)
    (ref.func $c_chroma)
  )

  ;; Native Wasm 3.0 exception tags for RDOQ fast-path aborts:
  ;;   $rdoq_all_zero(block_energy, lambda_q) -> block qualifies for zero-CBF skip
  ;;   $rdoq_qp_clamp(qp)                     -> out-of-range QP falls back to QP=26
  (tag $rdoq_all_zero (param i32 i32))
  (tag $rdoq_qp_clamp (param i32))

  (func (export "rdoq_throw_all_zero") (param $energy i32) (param $lam i32)
    (local.get $energy)
    (local.get $lam)
    (throw $rdoq_all_zero)
  )

  (func (export "rdoq_throw_qp_clamp") (param $qp i32)
    (local.get $qp)
    (throw $rdoq_qp_clamp)
  )

  ;; Typed function reference dispatch (call_ref) for context-mode rate/distortion kernel
  ;; mode: 0 = Intra Luma, 1 = Inter Residual, 2 = Chroma Residual
  (func (export "rdoq_eval_mode_ref")
    (param $mode i32) (param $coeff_ptr i32) (param $qout_ptr i32) (param $qp i32) (param $lambda_q i32)
    (result i32)
    (local $fn (ref $rdoq_rate_fn))
    (local $slot i32)
    (local.set $slot
      (if (result i32) (i32.ge_u (local.get $mode) (i32.const 3))
        (then (i32.const 1))
        (else (local.get $mode))
      )
    )
    (local.set $fn (ref.as_non_null (table.get $kernel_tbl (local.get $slot))))
    (call_ref $rdoq_rate_fn
      (local.get $coeff_ptr)
      (local.get $qout_ptr)
      (local.get $qp)
      (local.get $lambda_q)
      (local.get $fn)
    )
  )

  ;; Executes trellis DP inside nested Wasm 3.0 try_table handlers:
  ;;   - catches $rdoq_all_zero -> returns 0 (all-zero CBF=0 block)
  ;;   - catches $rdoq_qp_clamp -> retries at clamped safe QP=26
  (func (export "rdoq_run_trellis_guarded")
    (param $coeff_ptr i32) (param $qout_ptr i32) (param $qp i32) (param $mode i32)
    (result i32)
    (local $e0 i32)
    (local $e1 i32)
    (local $bad_qp i32)
    (local.set $bad_qp
      (block $on_qp (result i32)
        (try_table (catch $rdoq_qp_clamp $on_qp)
          (block $on_zero (result i32 i32)
            (try_table (catch $rdoq_all_zero $on_zero)
              (return (call $c_trellis (local.get $coeff_ptr) (local.get $qout_ptr) (local.get $qp) (local.get $mode)))
            )
            (return (i32.const 0))
          )
          (local.set $e1)
          (local.set $e0)
          ;; Zero-CBF skip confirmed: return negative encoded sentinel (-1 - (e0 & 0xff))
          (return (i32.sub (i32.const -1) (i32.and (local.get $e0) (i32.const 255))))
        )
        (return (i32.const 0))
      )
    )
    ;; Recover from out-of-range QP by clamping into [12, 46] and re-running
    (drop (local.get $bad_qp))
    (block $on_zero2 (result i32 i32)
      (try_table (catch $rdoq_all_zero $on_zero2)
        (return (call $c_trellis (local.get $coeff_ptr) (local.get $qout_ptr) (i32.const 26) (local.get $mode)))
      )
      (return (i32.const -1))
    )
    (drop)
    (drop)
    (i32.const -1)
  )
)

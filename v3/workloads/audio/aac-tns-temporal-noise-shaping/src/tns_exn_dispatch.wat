(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) + Typed Function References (call_ref)
  ;; for AAC TNS filter kernel dispatch and unstable Toeplitz matrix fallback recovery.

  (import "env" "tns_kernel_long_fwd" (func $c_long_fwd (param i32 i32 i32) (result i32)))
  (import "env" "tns_kernel_short_fwd" (func $c_short_fwd (param i32 i32 i32) (result i32)))
  (import "env" "tns_kernel_inv_synth" (func $c_inv_synth (param i32 i32 i32) (result i32)))
  (import "env" "tns_checked_levinson_c" (func $c_checked_levinson (param i32 i32 i32) (result i32)))

  (type $tns_kernel_t (func (param i32 i32 i32) (result i32)))

  ;; Declare functions eligible for ref.func
  (elem declare func $c_long_fwd $c_short_fwd $c_inv_synth)

  ;; Native Wasm 3.0 exception tag carrying error code (unstable reflection / zero energy)
  (tag $tns_unstable (param i32))

  (func (export "tns_throw_unstable") (param $code i32)
    (local.get $code)
    (throw $tns_unstable)
  )

  ;; Dispatch TNS spectral filter pass via Wasm 3.0 typed function reference (call_ref)
  ;; mode 0 = long forward FIR, mode 1 = short forward FIR, mode 2 = inverse synthesis IIR
  (func (export "tns_run_kernel_ref")
    (param $mode i32) (param $spec_ptr i32) (param $filter_ptr i32) (param $direction i32)
    (result i32)
    (local $fn (ref $tns_kernel_t))
    (if (i32.eq (local.get $mode) (i32.const 0))
      (then (local.set $fn (ref.func $c_long_fwd)))
      (else
        (if (i32.eq (local.get $mode) (i32.const 1))
          (then (local.set $fn (ref.func $c_short_fwd)))
          (else (local.set $fn (ref.func $c_inv_synth)))
        )
      )
    )
    (call_ref $tns_kernel_t
      (local.get $spec_ptr)
      (local.get $filter_ptr)
      (local.get $direction)
      (local.get $fn)
    )
  )

  ;; Execute Levinson-Durbin inside Wasm 3.0 try_table; if unstable, catch exception and
  ;; retry at safe half-order (or return -1 if order <= 2).
  (func (export "tns_try_levinson_or_fallback")
    (param $r_ptr i32) (param $filter_ptr i32) (param $order i32)
    (result i32)
    (local $err_code i32)
    (local $half_ord i32)
    (local.set $err_code
      (block $on_unstable (result i32)
        (try_table (catch $tns_unstable $on_unstable)
          (return (call $c_checked_levinson (local.get $r_ptr) (local.get $filter_ptr) (local.get $order)))
        )
        (return (i32.const 0))
      )
    )
    ;; Caught $tns_unstable: attempt lower-order regularized fallback
    (local.set $half_ord (i32.shr_s (local.get $order) (i32.const 1)))
    (if (i32.gt_s (local.get $half_ord) (i32.const 1))
      (then
        (block $on_second_fail (result i32)
          (try_table (catch $tns_unstable $on_second_fail)
            (return (call $c_checked_levinson (local.get $r_ptr) (local.get $filter_ptr) (local.get $half_ord)))
          )
          (return (i32.const 0))
        )
        (drop)
      )
    )
    ;; Fully rejected unstable matrix -> return negative diagnostic code
    (local.get $err_code)
  )
)

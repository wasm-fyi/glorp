(module
  (import "main" "memory" (memory $mem 1))
  (import "main" "dnssec_exec_step" (func $exec_step (param i32 i32) (result i64)))

  ;; Wasm 3.0 native exception tag carrying DNSSEC validation error code
  ;; -101: malformed wire name / pointer loop
  ;; -102: DS-to-DNSKEY key-tag or digest mismatch
  ;; -103: RRSIG expired / invalid inception / signer mismatch / signature failure
  ;; -104: NSEC3 closest-encloser / next-closer coverage failure
  (tag $dnssec_fault (param i32))

  (func (export "dnssec_throw_fault") (param $code i32)
    (local.get $code)
    (throw $dnssec_fault)
  )

  ;; Multi-value helper returning (status: i32, digest: i64)
  (func $run_step_mv (param $ctx i32) (param $step_idx i32) (result i32 i64)
    (local $res i64)
    (local.set $res (call $exec_step (local.get $ctx) (local.get $step_idx)))
    (i32.const 0)
    (local.get $res)
  )

  ;; Guarded DNSSEC stage runner using Wasm 3.0 try_table + multivalue recovery
  (func (export "dnssec_run_guarded") (param $ctx i32) (param $step_idx i32) (param $out_status_ptr i32) (result i64)
    (local $err i32)
    (local $st i32)
    (local $dig i64)
    (local.set $err
      (block $caught (result i32)
        (try_table (catch $dnssec_fault $caught)
          (call $run_step_mv (local.get $ctx) (local.get $step_idx))
          (local.set $dig)
          (local.set $st)
          (i32.store $mem (local.get $out_status_ptr) (local.get $st))
          (return (local.get $dig))
        )
        (i32.const -1)
      )
    )
    ;; Exception caught: record negative error code and return folded fault signature
    (i32.store $mem (local.get $out_status_ptr) (local.get $err))
    (i64.xor
      (i64.const 0xD455ECFA01700000)
      (i64.extend_i32_s (local.get $err))
    )
  )
)

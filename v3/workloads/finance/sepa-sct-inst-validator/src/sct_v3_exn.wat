(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) + Branch Hinting (@metadata.code.branch_hint)
  ;; for SEPA Instant (SCT Inst) 10s SLA, 100k EUR ceiling, and ISO 20022 validation.

  (import "env" "c_validate_sct_inst" (func $c_validate (param i32) (result i32)))

  (tag $sct_reject (param i32))

  (func (export "sct_throw_reject") (param $code i32)
    (local.get $code)
    (throw $sct_reject)
  )

  ;; Validate message inside a Wasm 3.0 try_table block.
  ;; Fast path (reason == 0) is branch-hinted likely (\01); exception throw path is unlikely (\00).
  (func (export "sct_checked_validate") (param $msg_ptr i32) (result i32)
    (local $reason i32)
    (block $on_reject (result i32)
      (try_table (catch $sct_reject $on_reject)
        (local.set $reason (call $c_validate (local.get $msg_ptr)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $reason) (i32.const 0))
          (then
            (local.get $reason)
            (throw $sct_reject)
          )
        )
        (return (i32.const 0))
      )
      (return (i32.const 0))
    )
    ;; Caught $sct_reject exception carrying EPC reason code (1..5)
  )
)

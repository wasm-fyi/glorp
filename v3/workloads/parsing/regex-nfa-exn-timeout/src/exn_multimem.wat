(module
  (import "env" "nim_regex_exec" (func $nim_regex_exec (param i32 i32 i32) (result i32)))

  ;; Wasm 3.0 typed exception for ReDoS backtracking step-budget exhaustion
  (tag $BacktrackLimitExceeded (param i32 i32)) ;; (steps_taken, pattern_id)

  ;; Secondary memory for out-of-band step-budget audit telemetry (multi-memory)
  ;; Each 16-byte record at slot*16: [pat_id:i32, status:i32, steps:i32, res:i32]
  (memory $audit_mem 1)

  (global $audit_count (mut i32) (i32.const 0))
  (global $timeout_count (mut i32) (i32.const 0))

  (func (export "exn_audit_reset")
    (memory.fill $audit_mem (i32.const 0) (i32.const 0) (i32.const 65536))
    (global.set $audit_count (i32.const 0))
    (global.set $timeout_count (i32.const 0))
  )

  ;; Called inside Nim backtracking loop: throws Wasm exception immediately on step overrun
  (func (export "exn_check_budget") (param $steps i32) (param $budget i32) (param $pat_id i32)
    (if (i32.gt_u (local.get $steps) (local.get $budget))
      (then
        (throw $BacktrackLimitExceeded (local.get $steps) (local.get $pat_id))
      )
    )
  )

  (func $write_audit (param $pat_id i32) (param $status i32) (param $steps i32) (param $res i32)
    (local $idx i32)
    (local $addr i32)
    (local.set $idx (global.get $audit_count))
    (if (i32.lt_u (local.get $idx) (i32.const 4096))
      (then
        (local.set $addr (i32.mul (local.get $idx) (i32.const 16)))
        (i32.store $audit_mem (local.get $addr) (local.get $pat_id))
        (i32.store $audit_mem (i32.add (local.get $addr) (i32.const 4)) (local.get $status))
        (i32.store $audit_mem (i32.add (local.get $addr) (i32.const 8)) (local.get $steps))
        (i32.store $audit_mem (i32.add (local.get $addr) (i32.const 12)) (local.get $res))
        (global.set $audit_count (i32.add (local.get $idx) (i32.const 1)))
      )
    )
  )

  ;; Executes Nim regex match inside Wasm 3.0 `try_table` catching `$BacktrackLimitExceeded`
  (func (export "regex_run_guarded") (param $pat_id i32) (param $case_id i32) (param $budget i32) (result i32)
    (local $steps i32)
    (local $caught_pat i32)
    (local $rc i32)
    (block $on_timeout (result i32 i32)
      (try_table (result i32)
        (catch $BacktrackLimitExceeded $on_timeout)
        (call $nim_regex_exec (local.get $pat_id) (local.get $case_id) (local.get $budget))
      )
      (local.set $rc)
      (call $write_audit (local.get $pat_id) (i32.const 1) (local.get $budget) (local.get $rc))
      (return (local.get $rc))
    )
    (local.set $caught_pat)
    (local.set $steps)
    (global.set $timeout_count (i32.add (global.get $timeout_count) (i32.const 1)))
    (call $write_audit (local.get $caught_pat) (i32.const 2) (local.get $steps) (i32.const -2))
    (i32.const -2)
  )

  (func (export "exn_audit_digest") (result i64)
    (local $i i32)
    (local $n i32)
    (local $addr i32)
    (local $h i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $n (global.get $audit_count))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $addr (i32.mul (local.get $i) (i32.const 16)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $audit_mem (local.get $addr)))
            (i64.const 1099511628211)
          )
        )
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $audit_mem (i32.add (local.get $addr) (i32.const 8))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.xor (local.get $h) (i64.shl (i64.extend_i32_u (global.get $timeout_count)) (i64.const 40)))
  )
)

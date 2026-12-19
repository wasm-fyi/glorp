(module
  (import "env" "memory" (memory $mem0 1))

  ;; Wasm 3.0 Exception Tag for invalid/duplicate/inverted intervals
  (tag $exn_invalid_interval (param i32 i32 i32)) ;; (interval_id, lo, hi)

  (global $fault_digest (mut i32) (i32.const 0x811c9dc5))

  (func (export "isl_exn_reset")
    (global.set $fault_digest (i32.const 0x811c9dc5))
  )

  (func $check_interval (param $id i32) (param $lo i32) (param $hi i32) (param $max_id i32)
    (if (i32.or
          (i32.ge_u (local.get $id) (local.get $max_id))
          (i32.gt_s (local.get $lo) (local.get $hi)))
      (then
        (throw $exn_invalid_interval (local.get $id) (local.get $lo) (local.get $hi))
      )
    )
  )

  ;; Validate interval bounds using Wasm 3.0 try_table / catch_ref / throw_ref.
  ;; Returns 1 if valid, -1 if caught invalid interval exception.
  (func (export "isl_validate_interval_exn") (param $id i32) (param $lo i32) (param $hi i32) (param $max_id i32) (result i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $a2 i32)
    (local $ex exnref)
    (block $on_invalid (result i32 i32 i32)
      (try_table (catch $exn_invalid_interval $on_invalid)
        (block $rethrow (result i32 i32 i32 exnref)
          (try_table (catch_ref $exn_invalid_interval $rethrow)
            (call $check_interval (local.get $id) (local.get $lo) (local.get $hi) (local.get $max_id))
            (return (i32.const 1))
          )
          (return (i32.const 1))
        )
        (local.set $ex)
        (local.set $a2)
        (local.set $a1)
        (local.set $a0)
        (throw_ref (local.get $ex))
      )
      (return (i32.const 1))
    )
    (local.set $a2)
    (local.set $a1)
    (local.set $a0)
    (global.set $fault_digest
      (i32.mul
        (i32.xor
          (global.get $fault_digest)
          (i32.xor
            (i32.shl (local.get $a0) (i32.const 7))
            (i32.xor (local.get $a1) (i32.shl (local.get $a2) (i32.const 3)))))
        (i32.const 16777619)))
    (i32.const -1)
  )

  (func (export "isl_exn_fault_digest") (result i32)
    (global.get $fault_digest)
  )
)

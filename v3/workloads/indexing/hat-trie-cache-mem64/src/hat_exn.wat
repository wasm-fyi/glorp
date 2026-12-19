(module
  (import "env" "memory" (memory $mem0 i64 1))
  (tag $exn_bucket_burst (param i32))

  ;; Check bucket key count against threshold using Wasm 3.0 try_table/throw.
  ;; Returns 1 if burst is required, 0 otherwise.
  (func $check_burst_inner (param $count i32) (param $threshold i32) (result i32)
    (if (i32.gt_u (local.get $count) (local.get $threshold))
      (then (throw $exn_bucket_burst (local.get $count)))
    )
    (i32.const 0)
  )

  (func (export "hat_check_burst_exn") (param $count i32) (param $threshold i32) (result i32)
    (block $on_burst (result i32)
      (return
        (try_table (result i32) (catch $exn_bucket_burst $on_burst)
          (call $check_burst_inner (local.get $count) (local.get $threshold))
        )
      )
    )
    (drop)
    (i32.const 1)
  )
)

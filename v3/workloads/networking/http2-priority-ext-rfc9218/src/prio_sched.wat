(module
  (import "env" "memory" (memory $mem 1))

  ;; Extended-const global + base table offsets for urgency bucket dispatch
  (global $QUANTUM_STEP i32 (i32.const 256))
  (global $QUANTUM_MAX  i32 (i32.add (i32.const 1024) (i32.mul (i32.const 7) (i32.const 256))))

  ;; Multivalue helper returning (highest_nonempty_urgency: i32, base_quantum: i32)
  ;; Uses Wasm 3.0 branch-hinting on urgency scan (u=0..7).
  (func $pick_urgency_mv (param $active_mask i32) (result i32 i32)
    (local $u i32)
    (local.set $u (i32.const 0))
    (loop $scan
      ;; Most loops check lower urgency buckets first; branch-hint hit when bit set
      (@metadata.code.branch_hint "\00")
      (if (i32.and (local.get $active_mask) (i32.shl (i32.const 1) (local.get $u)))
        (then
          (return
            (local.get $u)
            (i32.sub
              (global.get $QUANTUM_MAX)
              (i32.mul (local.get $u) (global.get $QUANTUM_STEP))))
        )
      )
      (local.set $u (i32.add (local.get $u) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $scan (i32.lt_u (local.get $u) (i32.const 8)))
    )
    (i32.const -1)
    (i32.const 0)
  )

  ;; Selects highest-priority non-empty urgency bucket via multivalue + branch-hinting,
  ;; writes quantum to out_quantum_ptr, and returns urgency u (or -1 if all empty).
  (func (export "rfc9218_pick_bucket_hint") (param $active_mask i32) (param $out_quantum_ptr i32) (result i32)
    (local $u i32)
    (local $q i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $active_mask))
      (then (return (i32.const -1)))
    )
    (call $pick_urgency_mv (local.get $active_mask))
    (local.set $q)
    (local.set $u)
    (i32.store $mem (local.get $out_quantum_ptr) (local.get $q))
    (local.get $u)
  )
)

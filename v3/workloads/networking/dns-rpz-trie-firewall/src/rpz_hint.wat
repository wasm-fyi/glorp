(module
  (import "main" "memory" (memory $mem i64 1))

  ;; Memory64 branch-hinted open-addressed RPZ edge probe.
  ;; Slot layout (16 bytes):
  ;;   [0..8)  : u64 key = ((parent_idx as u64) << 32) | (label_hash32 as u64)
  ;;             (0 = empty slot; real keys have bit 63 set as sentinel)
  ;;   [8..12) : u32 child_node_idx
  ;;   [12..16): u32 label_len_tag
  (func (export "rpz_probe_edge_m64")
    (param $table_ptr i64) (param $mask i64) (param $key i64) (param $want_tag i32)
    (result i32)
    (local $idx i64)
    (local $addr i64)
    (local $slot_key i64)
    (local $slot_tag i32)

    ;; Mix key bits for initial probe slot
    (local.set $idx
      (i64.and
        (i64.xor (local.get $key) (i64.shr_u (local.get $key) (i64.const 29)))
        (local.get $mask)))

    (loop $probe
      (local.set $addr
        (i64.add (local.get $table_ptr) (i64.shl (local.get $idx) (i64.const 4))))
      (local.set $slot_key (i64.load $mem (local.get $addr)))

      ;; Empty slot -> miss (common for clean queries)
      (@metadata.code.branch_hint "\00")
      (if (i64.eqz (local.get $slot_key))
        (then (return (i32.const -1)))
      )

      ;; Key match -> check exact tag and return child node index
      (@metadata.code.branch_hint "\01")
      (if (i64.eq (local.get $slot_key) (local.get $key))
        (then
          (local.set $slot_tag (i32.load $mem (i64.add (local.get $addr) (i64.const 12))))
          (@metadata.code.branch_hint "\01")
          (if (i32.eq (local.get $slot_tag) (local.get $want_tag))
            (then
              (return (i32.load $mem (i64.add (local.get $addr) (i64.const 8))))
            )
          )
        )
      )

      (local.set $idx (i64.and (i64.add (local.get $idx) (i64.const 1)) (local.get $mask)))
      (br $probe)
    )
    (i32.const -1)
  )
)

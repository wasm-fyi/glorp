(module
  (import "main" "memory" (memory $m0 i64 1))
  ;; Secondary memory64 slab storing 32-byte packet index records:
  ;; [0..8):   u64 64-bit stream offset
  ;; [8..12):  u32 captured length
  ;; [12..16): u32 packed (vlan_count << 16 | l3_proto << 8 | l4_proto)
  ;; [16..24): u64 flow 5-tuple hash
  ;; [24..32): u64 timestamp ns
  (memory $pkt_index_mem i64 8)

  (func (export "idx_reset")
    (memory.fill $pkt_index_mem (i64.const 0) (i32.const 0) (i64.const 524288))
  )

  (func (export "idx_write_entry")
    (param $slot i64)
    (param $off64 i64)
    (param $cap_len i32)
    (param $proto_packed i32)
    (param $flow_hash i64)
    (param $ts_ns i64)
    (local $addr i64)
    (local.set $addr (i64.mul (local.get $slot) (i64.const 32)))
    (i64.store $pkt_index_mem (local.get $addr) (local.get $off64))
    (i32.store $pkt_index_mem (i64.add (local.get $addr) (i64.const 8)) (local.get $cap_len))
    (i32.store $pkt_index_mem (i64.add (local.get $addr) (i64.const 12)) (local.get $proto_packed))
    (i64.store $pkt_index_mem (i64.add (local.get $addr) (i64.const 16)) (local.get $flow_hash))
    (i64.store $pkt_index_mem (i64.add (local.get $addr) (i64.const 24)) (local.get $ts_ns))
  )

  (func (export "idx_read_offset") (param $slot i64) (result i64)
    (i64.load $pkt_index_mem (i64.mul (local.get $slot) (i64.const 32)))
  )

  (func (export "idx_digest") (param $count i64) (result i64)
    (local $i i64)
    (local $addr i64)
    (local $h i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $count)))
        (local.set $addr (i64.mul (local.get $i) (i64.const 32)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $pkt_index_mem (local.get $addr)))
            (i64.const 1099511628211)
          )
        )
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $pkt_index_mem (i64.add (local.get $addr) (i64.const 8))))
            (i64.const 1099511628211)
          )
        )
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $pkt_index_mem (i64.add (local.get $addr) (i64.const 16))))
            (i64.const 1099511628211)
          )
        )
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $pkt_index_mem (i64.add (local.get $addr) (i64.const 24))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)

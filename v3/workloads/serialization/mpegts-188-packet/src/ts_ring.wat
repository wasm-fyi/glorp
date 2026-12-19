(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary Memory 1: dedicated MPEG-TS 188-byte packet ring buffer (2 pages = 128 KiB)
  (memory $ts_mem 2)

  (func (export "ts_mem_reset")
    (memory.fill $ts_mem (i32.const 0) (i32.const 0) (i32.const 32768))
  )

  ;; Write one 188-byte TS packet from $mem0[user_ptr] into $ts_mem[pkt_idx * 188]
  (func (export "ts_mem_write_pkt") (param $pkt_idx i32) (param $user_ptr i32)
    (local $dst i32)
    (local $i i32)
    (local.set $dst (i32.mul (local.get $pkt_idx) (i32.const 188)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 188)))
        (i32.store8 $ts_mem
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u $mem0 (i32.add (local.get $user_ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Read one 188-byte TS packet from $ts_mem[pkt_idx * 188] into $mem0[user_ptr]
  (func (export "ts_mem_read_pkt") (param $pkt_idx i32) (param $user_ptr i32)
    (local $src i32)
    (local $i i32)
    (local.set $src (i32.mul (local.get $pkt_idx) (i32.const 188)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 188)))
        (i32.store8 $mem0
          (i32.add (local.get $user_ptr) (local.get $i))
          (i32.load8_u $ts_mem (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Verify 0x47 sync byte across N packets directly in $ts_mem
  (func (export "ts_mem_verify_sync") (param $num_pkts i32) (result i32)
    (local $i i32)
    (local $ok i32)
    (local.set $i (i32.const 0))
    (local.set $ok (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $num_pkts)))
        (if (i32.eq (i32.load8_u $ts_mem (i32.mul (local.get $i) (i32.const 188))) (i32.const 0x47))
          (then (local.set $ok (i32.add (local.get $ok) (i32.const 1))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $ok)
  )
)

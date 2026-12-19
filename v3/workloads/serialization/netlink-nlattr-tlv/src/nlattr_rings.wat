(module
  (import "env" "memory" (memory $user_mem 1))
  ;; Memory 1: dedicated kernel netlink TX/RX ring buffer (2 pages = 128 KiB)
  ;; Layout:
  ;;   0..65535:     TX ring (userspace -> kernel)
  ;;   65536..131071: RX ring (kernel -> userspace)
  (memory $kernel_ring 2)

  (global $tx_head (mut i32) (i32.const 0))
  (global $rx_head (mut i32) (i32.const 65536))

  (func (export "nl_ring_reset")
    (global.set $tx_head (i32.const 0))
    (global.set $rx_head (i32.const 65536))
    (memory.fill $kernel_ring (i32.const 0) (i32.const 0) (i32.const 4096))
  )

  ;; Copy frame from $user_mem[user_ptr..user_ptr+len] into $kernel_ring TX area, return ring offset
  (func (export "nl_ring_tx_push") (param $user_ptr i32) (param $len i32) (result i32)
    (local $off i32)
    (local $aligned i32)
    (local $i i32)
    (local.set $aligned (i32.and (i32.add (local.get $len) (i32.const 3)) (i32.const -4)))
    (local.set $off (global.get $tx_head))
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_u (i32.add (local.get $off) (local.get $aligned)) (i32.const 65536))
      (then (return (i32.const -1)))
    )
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 $kernel_ring
          (i32.add (local.get $off) (local.get $i))
          (i32.load8_u $user_mem (i32.add (local.get $user_ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $tx_head (i32.add (local.get $off) (local.get $aligned)))
    (local.get $off)
  )

  ;; Copy TX ring message into RX ring (simulating kernel rtnetlink ack/dump) and return RX offset
  (func (export "nl_ring_kernel_echo_rx") (param $tx_off i32) (param $len i32) (result i32)
    (local $rx_off i32)
    (local $aligned i32)
    (local.set $aligned (i32.and (i32.add (local.get $len) (i32.const 3)) (i32.const -4)))
    (local.set $rx_off (global.get $rx_head))
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_u (i32.add (local.get $rx_off) (local.get $aligned)) (i32.const 131072))
      (then (return (i32.const -1)))
    )
    ;; Cross-memory copy via loop? Use byte copy inside $kernel_ring with bulk memory.copy!
    (memory.copy $kernel_ring $kernel_ring (local.get $rx_off) (local.get $tx_off) (local.get $len))
    (global.set $rx_head (i32.add (local.get $rx_off) (local.get $aligned)))
    (local.get $rx_off)
  )

  ;; Copy from $kernel_ring[ring_off..ring_off+len] into $user_mem[user_ptr..]
  (func (export "nl_ring_rx_pop") (param $ring_off i32) (param $user_ptr i32) (param $len i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 $user_mem
          (i32.add (local.get $user_ptr) (local.get $i))
          (i32.load8_u $kernel_ring (i32.add (local.get $ring_off) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Validate nlattr TLV chain directly inside $kernel_ring with branch-hinting
  ;; Returns number of top-level attributes if valid, or -1 on malformed TLV
  (func $validate_nlattr_span (param $off i32) (param $span_len i32) (result i32)
    (local $pos i32)
    (local $end i32)
    (local $nla_len i32)
    (local $nla_type i32)
    (local $step i32)
    (local $count i32)
    (local $sub i32)

    (local.set $pos (local.get $off))
    (local.set $end (i32.add (local.get $off) (local.get $span_len)))
    (local.set $count (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.gt_u (i32.add (local.get $pos) (i32.const 4)) (local.get $end)))
        (local.set $nla_len (i32.load16_u $kernel_ring (local.get $pos)))
        (local.set $nla_type (i32.load16_u $kernel_ring (i32.add (local.get $pos) (i32.const 2))))

        ;; Malformed length < 4 is unlikely -> hint 0
        (@metadata.code.branch_hint "\00")
        (if (i32.lt_u (local.get $nla_len) (i32.const 4))
          (then (return (i32.const -1)))
        )
        ;; Out-of-bounds attribute length is unlikely -> hint 0
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (i32.add (local.get $pos) (local.get $nla_len)) (local.get $end))
          (then (return (i32.const -1)))
        )

        ;; Most attributes are leaf TLVs; NLA_F_NESTED (0x8000) is less common -> hint 0
        (@metadata.code.branch_hint "\00")
        (if (i32.and (local.get $nla_type) (i32.const 0x8000))
          (then
            (local.set $sub
              (call $validate_nlattr_span
                (i32.add (local.get $pos) (i32.const 4))
                (i32.sub (local.get $nla_len) (i32.const 4))))
            (@metadata.code.branch_hint "\00")
            (if (i32.lt_s (local.get $sub) (i32.const 0))
              (then (return (i32.const -1)))
            )
            (local.set $count (i32.add (local.get $count) (local.get $sub)))
          )
        )

        (local.set $count (i32.add (local.get $count) (i32.const 1)))
        (local.set $step (i32.and (i32.add (local.get $nla_len) (i32.const 3)) (i32.const -4)))
        (local.set $pos (i32.add (local.get $pos) (local.get $step)))
        (br $lp)
      )
    )
    (local.get $count)
  )

  (func (export "nl_ring_validate_attrs") (param $ring_off i32) (param $hdr_payload_off i32) (param $msg_len i32) (result i32)
    (local $attr_start i32)
    (local $attr_len i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.ge_u (local.get $msg_len) (local.get $hdr_payload_off))
      (then
        (local.set $attr_start (i32.add (local.get $ring_off) (local.get $hdr_payload_off)))
        (local.set $attr_len (i32.sub (local.get $msg_len) (local.get $hdr_payload_off)))
        (return (call $validate_nlattr_span (local.get $attr_start) (local.get $attr_len)))
      )
    )
    (i32.const -1)
  )
)

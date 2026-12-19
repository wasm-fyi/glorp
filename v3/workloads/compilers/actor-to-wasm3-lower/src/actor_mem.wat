(module
  (import "main" "memory" (memory $m0 1))
  (memory $actor_mem 2)

  ;; Zero-initialize isolated actor memory region for deterministic idempotency
  (func (export "mm_reset") (param $bytes i32)
    (memory.fill $actor_mem (i32.const 0) (i32.const 0) (local.get $bytes))
  )

  (func (export "mm_write_u32") (param $off i32) (param $val i32)
    (i32.store $actor_mem (local.get $off) (local.get $val))
  )

  (func (export "mm_read_u32") (param $off i32) (result i32)
    (i32.load $actor_mem (local.get $off))
  )

  ;; Mailbox header at mbox_off: [0]=head, [4]=tail, [8..]=ring of (tag, payload) 8B entries
  (func (export "mm_mailbox_push") (param $mbox i32) (param $mask i32) (param $tag i32) (param $payload i32) (result i32)
    (local $head i32)
    (local $tail i32)
    (local $next i32)
    (local $slot i32)
    (local.set $head (i32.load $actor_mem (local.get $mbox)))
    (local.set $tail (i32.load $actor_mem (i32.add (local.get $mbox) (i32.const 4))))
    (local.set $next (i32.and (i32.add (local.get $tail) (i32.const 1)) (local.get $mask)))
    (if (i32.eq (local.get $next) (local.get $head))
      (then (return (i32.const 0)))
    )
    (local.set $slot
      (i32.add
        (i32.add (local.get $mbox) (i32.const 8))
        (i32.shl (local.get $tail) (i32.const 3))
      )
    )
    (i32.store $actor_mem (local.get $slot) (local.get $tag))
    (i32.store $actor_mem (i32.add (local.get $slot) (i32.const 4)) (local.get $payload))
    (i32.store $actor_mem (i32.add (local.get $mbox) (i32.const 4)) (local.get $next))
    (i32.const 1)
  )

  ;; Returns ((u64)1 << 63) | ((u64)tag << 32) | payload if non-empty, else 0
  (func (export "mm_mailbox_pop") (param $mbox i32) (param $mask i32) (result i64)
    (local $head i32)
    (local $tail i32)
    (local $slot i32)
    (local $tag i32)
    (local $payload i32)
    (local.set $head (i32.load $actor_mem (local.get $mbox)))
    (local.set $tail (i32.load $actor_mem (i32.add (local.get $mbox) (i32.const 4))))
    (if (i32.eq (local.get $head) (local.get $tail))
      (then (return (i64.const 0)))
    )
    (local.set $slot
      (i32.add
        (i32.add (local.get $mbox) (i32.const 8))
        (i32.shl (local.get $head) (i32.const 3))
      )
    )
    (local.set $tag (i32.load $actor_mem (local.get $slot)))
    (local.set $payload (i32.load $actor_mem (i32.add (local.get $slot) (i32.const 4))))
    (i32.store $actor_mem (local.get $mbox)
      (i32.and (i32.add (local.get $head) (i32.const 1)) (local.get $mask))
    )
    (i64.or
      (i64.const 0x8000000000000000)
      (i64.or
        (i64.shl (i64.extend_i32_u (local.get $tag)) (i64.const 32))
        (i64.extend_i32_u (local.get $payload))
      )
    )
  )

  (func (export "mm_hash_region") (param $start i32) (param $words i32) (result i32)
    (local $i i32)
    (local $h i32)
    (local.set $h (i32.const 0x811c9dc5))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $words))
        (then
          (local.set $h
            (i32.mul
              (i32.xor
                (local.get $h)
                (i32.load $actor_mem (i32.add (local.get $start) (i32.shl (local.get $i) (i32.const 2))))
              )
              (i32.const 0x01000193)
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $h)
  )
)

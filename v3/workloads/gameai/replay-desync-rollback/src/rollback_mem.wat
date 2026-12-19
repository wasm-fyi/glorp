(module
  (import "env" "memory" (memory $m0 1))

  ;; Dedicated secondary linear memory (8 pages = 512 KiB) holding the GGPO
  ;; 16-slot snapshot ring buffer and per-slot FNV-1a checksum audit table.
  (memory $snapshot_mem 8)

  ;; Wasm 3.0 extended-const globals: 16 slots x 4096-byte slot stride
  (global $RING_SLOTS i32 (i32.add (i32.const 8) (i32.mul (i32.const 2) (i32.const 4))))
  (global $SLOT_STRIDE i32 (i32.mul (i32.const 64) (i32.const 64)))
  (global $HASH_TABLE_OFF i32 (i32.mul (i32.const 16) (i32.const 4096)))

  (tag $tag_desync_detected (param i32))

  (func (export "rb_snapshot_reset")
    (memory.fill $snapshot_mem (i32.const 0) (i32.const 0) (i32.const 66048))
  )

  ;; Save GameState struct from primary memory $m0 into secondary $snapshot_mem ring slot
  (func (export "rb_save_snapshot")
    (param $slot i32)
    (param $src_ptr i32)
    (param $byte_len i32)
    (param $fnv_lo i32)
    (param $fnv_hi i32)
    (local $idx i32)
    (local $dst i32)
    (local $hoff i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $RING_SLOTS) (i32.const 1))))
    (local.set $dst (i32.mul (local.get $idx) (global.get $SLOT_STRIDE)))
    (memory.copy $snapshot_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $byte_len))
    (local.set $hoff (i32.add (global.get $HASH_TABLE_OFF) (i32.shl (local.get $idx) (i32.const 3))))
    (i32.store $snapshot_mem (local.get $hoff) (local.get $fnv_lo))
    (i32.store $snapshot_mem (i32.add (local.get $hoff) (i32.const 4)) (local.get $fnv_hi))
  )

  ;; Restore GameState struct from secondary $snapshot_mem back to primary memory $m0
  (func (export "rb_load_snapshot")
    (param $slot i32)
    (param $dst_ptr i32)
    (param $byte_len i32)
    (local $idx i32)
    (local $src i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $RING_SLOTS) (i32.const 1))))
    (local.set $src (i32.mul (local.get $idx) (global.get $SLOT_STRIDE)))
    (memory.copy $m0 $snapshot_mem (local.get $dst_ptr) (local.get $src) (local.get $byte_len))
  )

  ;; Tail-recursive FNV-1a 64-bit byte-chunk verifier over primary memory $m0 (4 bytes/step)
  (func $fnv64_words_tail (param $ptr i32) (param $words i32) (param $h i64) (result i64)
    (local $w i64)
    (if (i32.le_s (local.get $words) (i32.const 0))
      (then (return (local.get $h)))
    )
    (local.set $w (i64.load32_u $m0 (local.get $ptr)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $w)) (i64.const 1099511628211)))
    (return_call $fnv64_words_tail
      (i32.add (local.get $ptr) (i32.const 4))
      (i32.sub (local.get $words) (i32.const 1))
      (local.get $h))
  )

  (func $verify_slot_inner (param $slot i32) (param $state_ptr i32) (param $word_len i32)
    (local $idx i32)
    (local $hoff i32)
    (local $stored i64)
    (local $actual i64)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $RING_SLOTS) (i32.const 1))))
    (local.set $hoff (i32.add (global.get $HASH_TABLE_OFF) (i32.shl (local.get $idx) (i32.const 3))))
    (local.set $stored (i64.load $snapshot_mem (local.get $hoff)))
    (local.set $actual (call $fnv64_words_tail (local.get $state_ptr) (local.get $word_len) (i64.const 14695981039346656037)))
    (if (i64.ne (local.get $stored) (local.get $actual))
      (then (throw $tag_desync_detected (local.get $slot)))
    )
  )

  ;; Verifies current state against stored slot checksum using Wasm 3.0 try_table/throw.
  ;; Returns 0 on bit-exact match, 1 if desync detected.
  (func (export "rb_verify_slot_exn") (param $slot i32) (param $state_ptr i32) (param $word_len i32) (result i32)
    (block $on_desync (result i32)
      (try_table (catch $tag_desync_detected $on_desync)
        (call $verify_slot_inner (local.get $slot) (local.get $state_ptr) (local.get $word_len))
        (return (i32.const 0))
      )
    )
    (drop)
    (i32.const 1)
  )
)

(module
  ;; Wasm 3.0 multi-memory 5-frame field ring buffer & combing telemetry archive
  ;; Frame = 160x120 = 19,200 bytes -> top field = 9,600 bytes, bottom field = 9,600 bytes
  ;; Slot stride = 20,480 bytes (5 slots = 102,400 bytes), telemetry log at 131,072+
  (import "env" "memory" (memory $m0 1))
  (memory $field_ring 6)

  (global $SLOT_STRIDE i32 (i32.mul (i32.const 10240) (i32.const 2)))
  (global $FIELD_BYTES i32 (i32.mul (i32.const 160) (i32.const 60)))
  (global $LOG_BASE    i32 (i32.add (i32.const 131072) (i32.const 0)))
  (global $frames_pushed (mut i32) (i32.const 0))

  (func (export "ivtc_mm_reset")
    (global.set $frames_pushed (i32.const 0))
    (memory.fill $field_ring (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "ivtc_ring_push_fields") (param $slot i32) (param $top_ptr i32) (param $bot_ptr i32)
    (local $base i32)
    (local.set $base (i32.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (memory.copy $field_ring $m0 (local.get $base) (local.get $top_ptr) (global.get $FIELD_BYTES))
    (memory.copy $field_ring $m0
      (i32.add (local.get $base) (global.get $FIELD_BYTES))
      (local.get $bot_ptr)
      (global.get $FIELD_BYTES))
    (global.set $frames_pushed (i32.add (global.get $frames_pushed) (i32.const 1)))
  )

  (func (export "ivtc_ring_load_fields") (param $slot i32) (param $top_dst i32) (param $bot_dst i32)
    (local $base i32)
    (local.set $base (i32.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (memory.copy $m0 $field_ring (local.get $top_dst) (local.get $base) (global.get $FIELD_BYTES))
    (memory.copy $m0 $field_ring
      (local.get $bot_dst)
      (i32.add (local.get $base) (global.get $FIELD_BYTES))
      (global.get $FIELD_BYTES))
  )

  (func (export "ivtc_log_metric") (param $idx i32) (param $comb i32) (param $top_sad i32) (param $bot_sad i32) (param $phase i32)
    (local $addr i32)
    (if (i32.lt_u (local.get $idx) (i32.const 1024))
      (then
        (local.set $addr (i32.add (global.get $LOG_BASE) (i32.mul (local.get $idx) (i32.const 16))))
        (i32.store $field_ring (local.get $addr) (local.get $comb))
        (i32.store $field_ring (i32.add (local.get $addr) (i32.const 4)) (local.get $top_sad))
        (i32.store $field_ring (i32.add (local.get $addr) (i32.const 8)) (local.get $bot_sad))
        (i32.store $field_ring (i32.add (local.get $addr) (i32.const 12)) (local.get $phase))
      )
    )
  )

  (func (export "ivtc_frames_pushed") (result i32)
    (global.get $frames_pushed)
  )
)

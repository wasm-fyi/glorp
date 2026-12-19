(module
  (import "env" "memory" (memory $m0 1))

  ;; Secondary linear memory (4 pages = 256 KiB) for JSSP elite schedule archive
  ;; and makespan/signature verification table.
  (memory $archive_mem 4)

  ;; Wasm 3.0 extended-const globals: 16 archive slots x 1024 bytes stride
  (global $NUM_SLOTS i32 (i32.add (i32.const 8) (i32.mul (i32.const 2) (i32.const 4))))
  (global $SLOT_BYTES i32 (i32.mul (i32.const 32) (i32.const 32)))
  (global $META_BASE i32 (i32.mul (i32.const 16) (i32.const 1024)))

  (tag $tag_invalid_schedule (param i32))

  (func (export "jssp_mem_reset")
    (memory.fill $archive_mem (i32.const 0) (i32.const 0) (i32.const 20480))
  )

  ;; Copy elite schedule sequence from $m0 into $archive_mem and record makespan + signature
  (func (export "jssp_archive_push")
    (param $slot i32)
    (param $seq_ptr i32)
    (param $word_count i32)
    (param $makespan i32)
    (param $sig i64)
    (local $idx i32)
    (local $dst i32)
    (local $moff i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $NUM_SLOTS) (i32.const 1))))
    (local.set $dst (i32.mul (local.get $idx) (global.get $SLOT_BYTES)))
    (memory.copy $archive_mem $m0 (local.get $dst) (local.get $seq_ptr) (i32.shl (local.get $word_count) (i32.const 2)))
    ;; Meta entry per slot: 16 bytes (makespan i32, pad i32, sig i64)
    (local.set $moff (i32.add (global.get $META_BASE) (i32.shl (local.get $idx) (i32.const 4))))
    (i32.store $archive_mem (local.get $moff) (local.get $makespan))
    (i64.store $archive_mem (i32.add (local.get $moff) (i32.const 8)) (local.get $sig))
  )

  ;; Restore elite schedule sequence from $archive_mem back into $m0
  (func (export "jssp_archive_load")
    (param $slot i32)
    (param $dst_ptr i32)
    (param $word_count i32)
    (local $idx i32)
    (local $src i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $NUM_SLOTS) (i32.const 1))))
    (local.set $src (i32.mul (local.get $idx) (global.get $SLOT_BYTES)))
    (memory.copy $m0 $archive_mem (local.get $dst_ptr) (local.get $src) (i32.shl (local.get $word_count) (i32.const 2)))
  )

  ;; Tail-recursive FNV-1a digest over archived schedule in $archive_mem
  (func $digest_tail (param $ptr i32) (param $rem i32) (param $h i64) (result i64)
    (local $w i64)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $h)))
    )
    (local.set $w (i64.load32_u $archive_mem (local.get $ptr)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $w)) (i64.const 1099511628211)))
    (return_call $digest_tail
      (i32.add (local.get $ptr) (i32.const 4))
      (i32.sub (local.get $rem) (i32.const 1))
      (local.get $h))
  )

  (func (export "jssp_archive_digest_tail") (param $slot i32) (param $word_count i32) (param $init_h i64) (result i64)
    (local $idx i32)
    (local $src i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $NUM_SLOTS) (i32.const 1))))
    (local.set $src (i32.mul (local.get $idx) (global.get $SLOT_BYTES)))
    (return_call $digest_tail (local.get $src) (local.get $word_count) (local.get $init_h))
  )

  (func $check_archive_inner (param $slot i32) (param $expected_makespan i32)
    (local $idx i32)
    (local $moff i32)
    (local $stored i32)
    (local.set $idx (i32.and (local.get $slot) (i32.sub (global.get $NUM_SLOTS) (i32.const 1))))
    (local.set $moff (i32.add (global.get $META_BASE) (i32.shl (local.get $idx) (i32.const 4))))
    (local.set $stored (i32.load $archive_mem (local.get $moff)))
    (if (i32.ne (local.get $stored) (local.get $expected_makespan))
      (then (throw $tag_invalid_schedule (local.get $stored)))
    )
  )

  ;; Verifies archived makespan using Wasm 3.0 try_table/throw; returns 1 if valid, 0 if mismatch
  (func (export "jssp_archive_verify_exn") (param $slot i32) (param $expected_makespan i32) (result i32)
    (block $on_err (result i32)
      (try_table (catch $tag_invalid_schedule $on_err)
        (call $check_archive_inner (local.get $slot) (local.get $expected_makespan))
        (return (i32.const 1))
      )
    )
    (drop)
    (i32.const 0)
  )
)

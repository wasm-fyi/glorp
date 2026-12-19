(module
  ;; Wasm 3.0 Memory64 Slab for CHD Minimal Perfect Hash Router:
  ;;   0x000000 .. 0x0FFFFF (1 MiB): displaced bucket seed table (i32 per bucket)
  ;;   0x100000 .. 0x3FFFFF (3 MiB): 16-byte route verification slots:
  ;;     +0:  i64 fp64 (xxh64 route fingerprint)
  ;;     +8:  i32 target_id
  ;;     +12: i32 status_code
  (memory $chd64 i64 64 128)

  (func (export "chd64_reset")
    (memory.fill $chd64 (i64.const 0) (i32.const 0) (i64.const 0x200000))
  )

  (func (export "chd64_store_seed") (param $bucket i32) (param $seed i32)
    (local $addr i64)
    (local.set $addr (i64.shl (i64.extend_i32_u (local.get $bucket)) (i64.const 2)))
    (i32.store $chd64 (local.get $addr) (local.get $seed))
  )

  (func (export "chd64_load_seed") (param $bucket i32) (result i32)
    (local $addr i64)
    (local.set $addr (i64.shl (i64.extend_i32_u (local.get $bucket)) (i64.const 2)))
    (i32.load $chd64 (local.get $addr))
  )

  (func (export "chd64_store_slot") (param $slot i32) (param $fp64 i64) (param $target_id i32) (param $status i32)
    (local $addr i64)
    (local.set $addr
      (i64.add
        (i64.const 0x100000)
        (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 4))))
    (i64.store $chd64 offset=0 (local.get $addr) (local.get $fp64))
    (i32.store $chd64 offset=8 (local.get $addr) (local.get $target_id))
    (i32.store $chd64 offset=12 (local.get $addr) (local.get $status))
  )

  (func (export "chd64_probe_slot") (param $slot i32) (param $expected_fp i64) (result i64)
    (local $addr i64)
    (local $fp i64)
    (local.set $addr
      (i64.add
        (i64.const 0x100000)
        (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 4))))
    (local.set $fp (i64.load $chd64 offset=0 (local.get $addr)))
    (if (i64.ne (local.get $fp) (local.get $expected_fp))
      (then (return (i64.const -1)))
    )
    (i64.or
      (i64.shl (i64.extend_i32_u (i32.load $chd64 offset=8 (local.get $addr))) (i64.const 32))
      (i64.extend_i32_u (i32.load $chd64 offset=12 (local.get $addr))))
  )

  (func (export "chd64_sum_slots") (param $n i32) (result i64)
    (local $i i32)
    (local $addr i64)
    (local $acc i64)
    (local.set $addr (i64.const 0x100000))
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $n))
        (then
          (local.set $acc
            (i64.mul
              (i64.xor (local.get $acc) (i64.load $chd64 offset=0 (local.get $addr)))
              (i64.const 0x100000001b3)))
          (local.set $acc
            (i64.xor (local.get $acc) (i64.load $chd64 offset=8 (local.get $addr))))
          (local.set $addr (i64.add (local.get $addr) (i64.const 16)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $acc)
  )
)

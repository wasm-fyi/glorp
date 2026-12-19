(module
  ;; Memory 0: primary Nim wasm32 linear memory
  (import "env" "memory" (memory $m0 1))

  ;; Auxiliary Memory 1 ($lcp_mem): 1 MiB (16 pages) warm-start basis & Delassus archive
  ;;   [0x00000 .. 0x10000): Warm-start active basis arrays (up to 64 scenes x 1024 B)
  ;;   [0x10000 .. 0x80000): Warm-start impulse vectors z (f64) & tableau snapshots
  ;;   [0x80000 .. 0x80040): Telemetry counters
  (memory $lcp_mem 16)

  ;; Wasm 3.0 extended-const globals combining scene stride & base offsets
  (global $BASIS_STRIDE i32 (i32.mul (i32.const 16) (i32.const 64)))
  (global $IMP_BASE i32 (i32.add (i32.const 0x10000) (i32.const 0)))
  (global $IMP_STRIDE i32 (i32.mul (i32.const 128) (i32.const 8)))
  (global $HDR_BASE i32 (i32.add (i32.const 0x80000) (i32.const 0)))

  (func (export "lcp_mm_reset")
    (memory.fill $lcp_mem (i32.const 0) (i32.const 0) (i32.const 0x80040))
  )

  (func (export "lcp_mm_save_warm")
    (param $slot i32)
    (param $n i32)
    (param $basis_ptr i32)
    (param $z_ptr i32)
    (local $b_dst i32)
    (local $z_dst i32)
    (local.set $b_dst (i32.mul (local.get $slot) (global.get $BASIS_STRIDE)))
    (local.set $z_dst (i32.add (global.get $IMP_BASE) (i32.mul (local.get $slot) (global.get $IMP_STRIDE))))
    (memory.copy $lcp_mem $m0 (local.get $b_dst) (local.get $basis_ptr) (i32.shl (local.get $n) (i32.const 2)))
    (memory.copy $lcp_mem $m0 (local.get $z_dst) (local.get $z_ptr) (i32.shl (local.get $n) (i32.const 3)))
    (i32.store $lcp_mem (global.get $HDR_BASE)
      (i32.add (i32.load $lcp_mem (global.get $HDR_BASE)) (i32.const 1)))
  )

  (func (export "lcp_mm_load_warm")
    (param $slot i32)
    (param $n i32)
    (param $basis_ptr i32)
    (param $z_ptr i32)
    (local $b_src i32)
    (local $z_src i32)
    (local.set $b_src (i32.mul (local.get $slot) (global.get $BASIS_STRIDE)))
    (local.set $z_src (i32.add (global.get $IMP_BASE) (i32.mul (local.get $slot) (global.get $IMP_STRIDE))))
    (memory.copy $m0 $lcp_mem (local.get $basis_ptr) (local.get $b_src) (i32.shl (local.get $n) (i32.const 2)))
    (memory.copy $m0 $lcp_mem (local.get $z_ptr) (local.get $z_src) (i32.shl (local.get $n) (i32.const 3)))
  )

  (func (export "lcp_mm_warm_saves") (result i32)
    (i32.load $lcp_mem (global.get $HDR_BASE))
  )
)

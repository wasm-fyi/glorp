(module
  ;; Wasm 3.0 multi-memory + extended-const vocal stem & gain-reduction telemetry store
  (import "env" "memory" (memory $m0 1))

  ;; Memory 1 ($stem_mem): 8 pages = 512 KiB
  ;;   [0x00000 .. 0x10000): Dry vocal input archive (16,384 x f32)
  ;;   [0x10000 .. 0x20000): De-essed wet output archive (16,384 x f32)
  ;;   [0x20000 .. 0x30000): Per-sample gain-reduction trace (16,384 x f32)
  (memory $stem_mem 8)

  ;; Wasm 3.0 extended-const global offsets
  (global $DRY_BASE i32 (i32.add (i32.const 0) (i32.const 0)))
  (global $WET_BASE i32 (i32.add (i32.const 32768) (i32.const 32768)))
  (global $GR_BASE  i32 (i32.mul (i32.const 65536) (i32.const 2)))
  (global $blocks_committed (mut i32) (i32.const 0))

  (func (export "stem_mem_reset")
    (global.set $blocks_committed (i32.const 0))
    (memory.fill $stem_mem (i32.const 0) (i32.const 0) (i32.const 196608))
  )

  (func (export "stem_commit_block")
    (param $offset_bytes i32) (param $dry_ptr i32) (param $wet_ptr i32) (param $gr_ptr i32) (param $nbytes i32)
    (memory.copy $stem_mem $m0
      (i32.add (global.get $DRY_BASE) (local.get $offset_bytes))
      (local.get $dry_ptr)
      (local.get $nbytes))
    (memory.copy $stem_mem $m0
      (i32.add (global.get $WET_BASE) (local.get $offset_bytes))
      (local.get $wet_ptr)
      (local.get $nbytes))
    (memory.copy $stem_mem $m0
      (i32.add (global.get $GR_BASE) (local.get $offset_bytes))
      (local.get $gr_ptr)
      (local.get $nbytes))
    (global.set $blocks_committed (i32.add (global.get $blocks_committed) (i32.const 1)))
  )

  (func (export "stem_read_wet_block") (param $offset_bytes i32) (param $dst_ptr i32) (param $nbytes i32)
    (memory.copy $m0 $stem_mem
      (local.get $dst_ptr)
      (i32.add (global.get $WET_BASE) (local.get $offset_bytes))
      (local.get $nbytes))
  )

  (func (export "stem_blocks_committed") (result i32)
    (global.get $blocks_committed)
  )
)

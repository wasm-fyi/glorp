(module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Private Wasm 3.0 memory64 multi-memory bank ($vqm_bank, 4 pages = 256 KiB):
  ;;   FRAMES_BASE = 0x00000 : 8 frames x (128x96 = 12,288 B) = 98,304 B
  ;;   MASK_BASE   = 0x1A000 : 8 frames x 12,288 B flat-gradient / banding masks
  (memory $vqm_bank i64 4)

  ;; Wasm 3.0 extended-const 64-bit offsets
  (global $FRAMES_BASE i64 (i64.const 0))
  (global $MASK_BASE   i64 (i64.add (i64.mul (i64.const 8) (i64.const 12288)) (i64.const 8192)))

  (func (export "vqm_bank_reset")
    (memory.fill $vqm_bank (i64.const 0) (i32.const 0) (i64.const 212992))
  )

  (func (export "vqm_store_frame") (param $idx i32) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.add (global.get $FRAMES_BASE) (i64.mul (i64.extend_i32_u (local.get $idx)) (local.get $nbytes))))
    (memory.copy $vqm_bank $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
  )

  (func (export "vqm_load_frame") (param $idx i32) (param $dst_ptr i64) (param $nbytes i64)
    (local $src i64)
    (local.set $src (i64.add (global.get $FRAMES_BASE) (i64.mul (i64.extend_i32_u (local.get $idx)) (local.get $nbytes))))
    (memory.copy $m0 $vqm_bank (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
  )

  (func (export "vqm_store_mask") (param $idx i32) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.add (global.get $MASK_BASE) (i64.mul (i64.extend_i32_u (local.get $idx)) (local.get $nbytes))))
    (memory.copy $vqm_bank $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
  )

  ;; Computes temporal contour mask flicker count directly inside $vqm_bank
  (func (export "vqm_temporal_mask_diff") (param $idx_a i32) (param $idx_b i32) (param $nbytes i64) (result i32)
    (local $pa i64)
    (local $pb i64)
    (local $i i64)
    (local $cnt i32)
    (local $va i32)
    (local $vb i32)
    (local.set $pa (i64.add (global.get $MASK_BASE) (i64.mul (i64.extend_i32_u (local.get $idx_a)) (local.get $nbytes))))
    (local.set $pb (i64.add (global.get $MASK_BASE) (i64.mul (i64.extend_i32_u (local.get $idx_b)) (local.get $nbytes))))
    (local.set $i (i64.const 0))
    (local.set $cnt (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $nbytes)))
        (local.set $va (i32.load8_u $vqm_bank (i64.add (local.get $pa) (local.get $i))))
        (local.set $vb (i32.load8_u $vqm_bank (i64.add (local.get $pb) (local.get $i))))
        (if (i32.ne (local.get $va) (local.get $vb))
          (then (local.set $cnt (i32.add (local.get $cnt) (i32.const 1))))
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $cnt)
  )
)

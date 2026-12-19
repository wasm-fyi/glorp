(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Relaxed-SIMD 16-byte NDJSON structural delimiter classifier.
  ;; Packs four 16-bit bitmasks into a single i64:
  ;;   bits  0..15: '\n' (0x0A)
  ;;   bits 16..31: '"'  (0x22)
  ;;   bits 32..47: '\\' (0x5C)
  ;;   bits 48..63: '{' (0x7B) or '}' (0x7D)
  (func (export "rsimd_classify_block") (param $ptr i64) (result i64)
    (local $v v128)
    (local $lo_nib v128)
    (local $hi_nib v128)
    (local $lo_lut v128)
    (local $hi_lut v128)
    (local $cand v128)
    (local $nl_mask i64)
    (local $qt_mask i64)
    (local $bs_mask i64)
    (local $br_mask i64)
    (local $is_brace v128)

    (local.set $v (v128.load $m0 (local.get $ptr)))

    ;; Low nibble LUT: bits indicate candidate structural classes:
    ;;   0x0A ('\n'): low=0xA -> bit 0 (0x01)
    ;;   0x22 ('"'):  low=0x2 -> bit 1 (0x02)
    ;;   0x5C ('\\'): low=0xC -> bit 2 (0x04)
    ;;   0x7B ('{'):  low=0xB -> bit 3 (0x08)
    ;;   0x7D ('}'):  low=0xD -> bit 3 (0x08)
    (local.set $lo_nib (v128.and (local.get $v) (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15)))
    (local.set $lo_lut
      (i8x16.relaxed_swizzle
        (v128.const i8x16 0 0 2 0 0 0 0 0 0 0 1 8 4 8 0 0)
        (local.get $lo_nib)
      )
    )

    ;; High nibble LUT:
    ;;   0x0x -> bit 0 (0x01)
    ;;   0x2x -> bit 1 (0x02)
    ;;   0x5x -> bit 2 (0x04)
    ;;   0x7x -> bit 3 (0x08)
    (local.set $hi_nib (v128.and (i8x16.shr_u (local.get $v) (i32.const 4)) (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15)))
    (local.set $hi_lut
      (i8x16.relaxed_swizzle
        (v128.const i8x16 1 0 2 0 0 4 0 8 0 0 0 0 0 0 0 0)
        (local.get $hi_nib)
      )
    )

    (local.set $cand (v128.and (local.get $lo_lut) (local.get $hi_lut)))

    ;; Extract '\n' (bit 0) -> lane sign bit via shl 7, then bitmask
    (local.set $nl_mask
      (i64.extend_i32_u
        (i8x16.bitmask (i8x16.shl (v128.and (local.get $cand) (v128.const i8x16 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1)) (i32.const 7)))
      )
    )

    ;; Extract '"' (bit 1) -> shl 6
    (local.set $qt_mask
      (i64.extend_i32_u
        (i8x16.bitmask (i8x16.shl (v128.and (local.get $cand) (v128.const i8x16 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2)) (i32.const 6)))
      )
    )

    ;; Extract '\\' (bit 2) -> shl 5
    (local.set $bs_mask
      (i64.extend_i32_u
        (i8x16.bitmask (i8x16.shl (v128.and (local.get $cand) (v128.const i8x16 4 4 4 4 4 4 4 4 4 4 4 4 4 4 4 4)) (i32.const 5)))
      )
    )

    ;; Extract '{' / '}' (bit 3) using relaxed_laneselect with 0xFF / 0x00 mask
    (local.set $is_brace
      (i8x16.relaxed_laneselect
        (v128.const i8x16 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1)
        (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
        (i8x16.shl (v128.and (local.get $cand) (v128.const i8x16 8 8 8 8 8 8 8 8 8 8 8 8 8 8 8 8)) (i32.const 4))
      )
    )
    (local.set $br_mask (i64.extend_i32_u (i8x16.bitmask (local.get $is_brace))))

    (i64.or
      (local.get $nl_mask)
      (i64.or
        (i64.shl (local.get $qt_mask) (i64.const 16))
        (i64.or
          (i64.shl (local.get $bs_mask) (i64.const 32))
          (i64.shl (local.get $br_mask) (i64.const 48))
        )
      )
    )
  )
)

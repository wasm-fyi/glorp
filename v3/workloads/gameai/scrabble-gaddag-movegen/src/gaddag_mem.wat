(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated secondary 64-bit memory (48 pages = 3 MiB) storing:
  ;;   [0x000000 .. 0x020000): state_first_arc[state] (u32[])
  ;;   [0x020000 .. 0x260000): packed DAWG arcs (u64[]):
  ;;       bits 0..5:   symbol (0..25 = A..Z, 26 = '+' separator)
  ;;       bit  6:      is_terminal (accepts word on this arc)
  ;;       bit  7:      is_last_sibling
  ;;       bits 32..63: next_state (0 = leaf / no children)
  ;;   [0x260000 .. 0x264000): cross-check masks (2 x 225 x u32)
  (memory $gaddag_mem i64 48)

  ;; Wasm 3.0 extended-const offsets in secondary memory64
  (global $STATE_OFF i64 (i64.const 0x000000))
  (global $ARC_OFF   i64 (i64.add (i64.const 0x010000) (i64.const 0x010000)))
  (global $CROSS_OFF i64 (i64.add (i64.const 0x200000) (i64.const 0x060000)))

  (func (export "gaddag_mem_reset")
    (memory.fill $gaddag_mem (i64.const 0) (i32.const 0) (i64.const 0x264000))
  )

  (func (export "gaddag_upload_dawg")
    (param $state_ptr i64)
    (param $num_states i64)
    (param $arc_ptr i64)
    (param $num_arcs i64)
    (memory.copy $gaddag_mem $m0
      (global.get $STATE_OFF)
      (local.get $state_ptr)
      (i64.shl (local.get $num_states) (i64.const 2)))
    (memory.copy $gaddag_mem $m0
      (global.get $ARC_OFF)
      (local.get $arc_ptr)
      (i64.shl (local.get $num_arcs) (i64.const 3)))
  )

  (func (export "gaddag_upload_cross")
    (param $cross_ptr i64)
    (param $count i64)
    (memory.copy $gaddag_mem $m0
      (global.get $CROSS_OFF)
      (local.get $cross_ptr)
      (i64.shl (local.get $count) (i64.const 2)))
  )

  ;; Tail-recursive GADDAG sibling arc scan in secondary memory64.
  ;; Returns packed u64: (found: bit 63) | (is_term: bit 62) | next_state (bits 0..31).
  (func $find_arc_tail (param $arc_idx i64) (param $sym i32) (result i64)
    (local $arc i64)
    (local $asym i32)
    (local $term i64)
    (local $next i64)
    (local.set $arc (i64.load $gaddag_mem (i64.add (global.get $ARC_OFF) (i64.shl (local.get $arc_idx) (i64.const 3)))))
    (local.set $asym (i32.and (i32.wrap_i64 (local.get $arc)) (i32.const 63)))
    (if (i32.eq (local.get $asym) (local.get $sym))
      (then
        (local.set $term (i64.and (i64.shr_u (local.get $arc) (i64.const 6)) (i64.const 1)))
        (local.set $next (i64.shr_u (local.get $arc) (i64.const 32)))
        (return
          (i64.or
            (i64.or (i64.const 0x8000000000000000) (i64.shl (local.get $term) (i64.const 62)))
            (local.get $next)))
      )
    )
    ;; Bit 7 = is_last_sibling
    (if (i64.ne (i64.and (local.get $arc) (i64.const 128)) (i64.const 0))
      (then (return (i64.const 0)))
    )
    (return_call $find_arc_tail (i64.add (local.get $arc_idx) (i64.const 1)) (local.get $sym))
  )

  (func (export "gaddag_step_arc") (param $state i32) (param $sym i32) (result i64)
    (local $first_arc i32)
    (if (i32.le_s (local.get $state) (i32.const 0))
      (then (return (i64.const 0)))
    )
    (local.set $first_arc
      (i32.load $gaddag_mem
        (i64.add (global.get $STATE_OFF) (i64.shl (i64.extend_i32_u (local.get $state)) (i64.const 2)))))
    (if (i32.lt_s (local.get $first_arc) (i32.const 0))
      (then (return (i64.const 0)))
    )
    (return_call $find_arc_tail (i64.extend_i32_u (local.get $first_arc)) (local.get $sym))
  )

  ;; Vectorized relaxed-SIMD rack tile score checksum helper (16 byte tiles -> dot product)
  (func (export "gaddag_rack_simd_sig") (param $rack16_ptr i64) (param $weights16_ptr i64) (result i32)
    (local $r v128)
    (local $w v128)
    (local $d v128)
    (local.set $r (v128.load $m0 (local.get $rack16_ptr)))
    (local.set $w (v128.load $m0 (local.get $weights16_ptr)))
    (local.set $d (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $r) (local.get $w) (v128.const i32x4 0 0 0 0)))
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $d)) (i32x4.extract_lane 1 (local.get $d)))
      (i32.add (i32x4.extract_lane 2 (local.get $d)) (i32x4.extract_lane 3 (local.get $d))))
  )
)

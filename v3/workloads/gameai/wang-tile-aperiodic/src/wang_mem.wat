(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Secondary 64-bit linear memory (8 pages = 512 KiB) holding:
  ;;   [0x00000 .. 0x04000): 11-tile packed edge records (tile_id -> [E, N, W, S] u32x4)
  ;;   [0x10000 .. 0x20000): Solved grid tiles (u8 per cell)
  (memory $wang_slab i64 8)

  (global $TILE_LUT_OFF i64 (i64.const 0x00000))
  (global $GRID_OFF     i64 (i64.const 0x10000))

  (func (export "wang_mem_reset")
    (memory.fill $wang_slab (i64.const 0) (i32.const 0) (i64.const 0x20000))
  )

  ;; Upload the 11 Wang tile descriptors (11 * 16 bytes) and solved grid (w * h bytes)
  (func (export "wang_mem_upload")
    (param $lut_ptr i64)
    (param $grid_ptr i64)
    (param $cell_count i64)
    (memory.copy $wang_slab $m0
      (global.get $TILE_LUT_OFF)
      (local.get $lut_ptr)
      (i64.const 176))
    (memory.copy $wang_slab $m0
      (global.get $GRID_OFF)
      (local.get $grid_ptr)
      (local.get $cell_count))
  )

  ;; Tail-recursive edge-matching verifier across the solved grid in $wang_slab.
  ;; Uses relaxed-simd laneselect and multi-value return (valid_edges, color_checksum).
  (func $verify_row_tail
    (param $y i64)
    (param $x i64)
    (param $w i64)
    (param $h i64)
    (param $valid_acc i64)
    (param $chk_acc i64)
    (result i64 i64)
    (local $idx i64)
    (local $tid i64)
    (local $tvec v128)
    (local $r_tid i64)
    (local $u_tid i64)
    (local $rvec v128)
    (local $uvec v128)
    (local $nx i64)
    (local $ny i64)
    (local $match_r i32)
    (local $match_u i32)
    (local $lane_mask v128)
    (local $sel v128)

    (if (i64.ge_u (local.get $y) (local.get $h))
      (then (return (local.get $valid_acc) (local.get $chk_acc)))
    )

    (local.set $idx (i64.add (i64.mul (local.get $y) (local.get $w)) (local.get $x)))
    (local.set $tid (i64.load8_u $wang_slab (i64.add (global.get $GRID_OFF) (local.get $idx))))
    (local.set $tvec (v128.load $wang_slab (i64.add (global.get $TILE_LUT_OFF) (i64.shl (local.get $tid) (i64.const 4)))))

    (local.set $match_r (i32.const 1))
    (local.set $match_u (i32.const 1))

    (if (i64.lt_u (i64.add (local.get $x) (i64.const 1)) (local.get $w))
      (then
        (local.set $r_tid (i64.load8_u $wang_slab (i64.add (global.get $GRID_OFF) (i64.add (local.get $idx) (i64.const 1)))))
        (local.set $rvec (v128.load $wang_slab (i64.add (global.get $TILE_LUT_OFF) (i64.shl (local.get $r_tid) (i64.const 4)))))
        ;; Compare tile.E (lane 0) == right.W (lane 2)
        (local.set $match_r (i32.eq (i32x4.extract_lane 0 (local.get $tvec)) (i32x4.extract_lane 2 (local.get $rvec))))
      )
    )

    (if (i64.lt_u (i64.add (local.get $y) (i64.const 1)) (local.get $h))
      (then
        (local.set $u_tid (i64.load8_u $wang_slab (i64.add (global.get $GRID_OFF) (i64.add (local.get $idx) (local.get $w)))))
        (local.set $uvec (v128.load $wang_slab (i64.add (global.get $TILE_LUT_OFF) (i64.shl (local.get $u_tid) (i64.const 4)))))
        ;; Compare tile.N (lane 1) == up.S (lane 3)
        (local.set $match_u (i32.eq (i32x4.extract_lane 1 (local.get $tvec)) (i32x4.extract_lane 3 (local.get $uvec))))
      )
    )

    ;; Relaxed SIMD mask mix over tile edge colors for deterministic checksum contribution
    (local.set $lane_mask (i32x4.gt_s (local.get $tvec) (v128.const i32x4 1 1 1 1)))
    (local.set $sel (i32x4.relaxed_laneselect (local.get $tvec) (i32x4.add (local.get $tvec) (v128.const i32x4 5 7 11 13)) (local.get $lane_mask)))

    (local.set $chk_acc
      (i64.xor
        (i64.mul (local.get $chk_acc) (i64.const 1099511628211))
        (i64.extend_i32_u
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $sel)) (i32x4.extract_lane 1 (local.get $sel)))
            (i32.add (i32x4.extract_lane 2 (local.get $sel)) (i32x4.extract_lane 3 (local.get $sel)))))))

    (local.set $valid_acc
      (i64.add (local.get $valid_acc)
        (i64.extend_i32_u (i32.and (local.get $match_r) (local.get $match_u)))))

    (local.set $nx (i64.add (local.get $x) (i64.const 1)))
    (local.set $ny (local.get $y))
    (if (i64.ge_u (local.get $nx) (local.get $w))
      (then
        (local.set $nx (i64.const 0))
        (local.set $ny (i64.add (local.get $y) (i64.const 1)))
      )
    )

    (return_call $verify_row_tail
      (local.get $ny)
      (local.get $nx)
      (local.get $w)
      (local.get $h)
      (local.get $valid_acc)
      (local.get $chk_acc))
  )

  (func (export "wang_mem_verify") (param $w i64) (param $h i64) (param $out_chk_ptr i64) (result i64)
    (local $valid i64)
    (local $chk i64)
    (call $verify_row_tail (i64.const 0) (i64.const 0) (local.get $w) (local.get $h) (i64.const 0) (i64.const 14695981039346656037))
    (local.set $chk)
    (local.set $valid)
    (i64.store $m0 (local.get $out_chk_ptr) (local.get $chk))
    (local.get $valid)
  )
)

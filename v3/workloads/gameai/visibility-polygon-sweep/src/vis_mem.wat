(module
  ;; Primary 64-bit linear memory from Zig main module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Secondary 64-bit linear memory (16 pages = 1 MiB) storing visibility polygon vertices:
  ;;   Vertex i at offset i * 16: [x: f64, y: f64]
  (memory $vis_slab i64 16)

  (global $POLY_BASE i64 (i64.const 0x000000))

  (func (export "vis_mem_reset")
    (memory.fill $vis_slab (i64.const 0) (i32.const 0) (i64.const 0x080000))
  )

  ;; Upload generated polygon vertex array (each vertex is 16 bytes: 2 x f64) to $vis_slab
  (func (export "vis_mem_upload_poly") (param $src_ptr i64) (param $num_verts i64)
    (memory.copy $vis_slab $m0
      (global.get $POLY_BASE)
      (local.get $src_ptr)
      (i64.shl (local.get $num_verts) (i64.const 4)))
  )

  ;; Tail-recursive Shoelace double-area + perimeter-squared accumulator over $vis_slab
  ;; Returns (area_x2: f64, perimeter_sum: f64) via multi-value + return_call + relaxed-simd
  (func $poly_metrics_tail
    (param $i i64)
    (param $n i64)
    (param $acc_area f64)
    (param $acc_perim f64)
    (result f64 f64)
    (local $next i64)
    (local $p0 v128)
    (local $p1 v128)
    (local $dp v128)
    (local $cross f64)
    (local $dx f64)
    (local $dy f64)
    (local $d2 v128)
    (local $seg_len f64)

    (if (i64.ge_u (local.get $i) (local.get $n))
      (then (return (local.get $acc_area) (local.get $acc_perim)))
    )

    (local.set $next (i64.add (local.get $i) (i64.const 1)))
    (if (i64.eq (local.get $next) (local.get $n))
      (then (local.set $next (i64.const 0)))
    )

    (local.set $p0 (v128.load $vis_slab (i64.add (global.get $POLY_BASE) (i64.shl (local.get $i) (i64.const 4)))))
    (local.set $p1 (v128.load $vis_slab (i64.add (global.get $POLY_BASE) (i64.shl (local.get $next) (i64.const 4)))))
    (local.set $dp (f64x2.sub (local.get $p1) (local.get $p0)))

    ;; Cross product x0*y1 - y0*x1 using f64x2.relaxed_madd
    (local.set $cross
      (f64.sub
        (f64.mul (f64x2.extract_lane 0 (local.get $p0)) (f64x2.extract_lane 1 (local.get $p1)))
        (f64.mul (f64x2.extract_lane 1 (local.get $p0)) (f64x2.extract_lane 0 (local.get $p1)))))

    (local.set $d2 (f64x2.relaxed_madd (local.get $dp) (local.get $dp) (v128.const f64x2 0.0 0.0)))
    (local.set $dx (f64x2.extract_lane 0 (local.get $d2)))
    (local.set $dy (f64x2.extract_lane 1 (local.get $d2)))
    (local.set $seg_len (f64.sqrt (f64.add (local.get $dx) (local.get $dy))))

    (return_call $poly_metrics_tail
      (i64.add (local.get $i) (i64.const 1))
      (local.get $n)
      (f64.add (local.get $acc_area) (local.get $cross))
      (f64.add (local.get $acc_perim) (local.get $seg_len)))
  )

  (func (export "vis_mem_compute_metrics") (param $num_verts i64) (param $out_perim_ptr i64) (result f64)
    (local $area f64)
    (local $perim f64)
    (if (i64.lt_u (local.get $num_verts) (i64.const 3))
      (then
        (f64.store $m0 (local.get $out_perim_ptr) (f64.const 0.0))
        (return (f64.const 0.0))
      )
    )
    (call $poly_metrics_tail (i64.const 0) (local.get $num_verts) (f64.const 0.0) (f64.const 0.0))
    (local.set $perim)
    (local.set $area)
    (f64.store $m0 (local.get $out_perim_ptr) (local.get $perim))
    (local.get $area)
  )
)

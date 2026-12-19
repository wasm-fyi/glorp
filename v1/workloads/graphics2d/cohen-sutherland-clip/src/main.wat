(module
  ;; ==========================================================================
  ;; 2D Line-Segment Clipping Suite: 4-Bit Outcode Cohen-Sutherland &
  ;; Parametric t0/t1 Liang-Barsky (Handwritten Wasm 1.0 MVP)
  ;;
  ;; Linear memory layout (8 pages = 512 KiB):
  ;;   0x00000 .. 0x001FF : Viewport clip rectangles [xmin, ymin, xmax, ymax] (f64x4)
  ;;   0x00200 .. 0x0020F : Liang-Barsky parametric [t0, t1] scratch slot (f64x2)
  ;;   0x01000 .. 0x20FFF : Input segments SEG_IN (4096 * 32B: x0, y0, x1, y1 f64)
  ;;   0x21000 .. 0x40FFF : Cohen-Sutherland clipped output OUT_CS (4096 * 32B)
  ;;   0x41000 .. 0x60FFF : Liang-Barsky clipped output OUT_LB (4096 * 32B)
  ;;   0x61000 .. 0x61FFF : Cohen-Sutherland status flags ACC_CS (4096 bytes)
  ;;   0x62000 .. 0x62FFF : Liang-Barsky status flags ACC_LB (4096 bytes)
  ;; ==========================================================================
  (memory (export "memory") 8)

  ;; Memory base addresses
  (global $VIEWPORTS i32 (i32.const 0x00000))
  (global $LB_T_SLOT i32 (i32.const 0x00200))
  (global $SEG_IN i32 (i32.const 0x01000))
  (global $OUT_CS i32 (i32.const 0x21000))
  (global $OUT_LB i32 (i32.const 0x41000))
  (global $ACC_CS i32 (i32.const 0x61000))
  (global $ACC_LB i32 (i32.const 0x62000))

  ;; 4-bit Cohen-Sutherland outcode flags
  (global $OUT_LEFT i32 (i32.const 1))
  (global $OUT_RIGHT i32 (i32.const 2))
  (global $OUT_BOTTOM i32 (i32.const 4))
  (global $OUT_TOP i32 (i32.const 8))

  ;; --------------------------------------------------------------------------
  ;; Mix64 hash helper
  ;; --------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.xor (local.get $h) (i64.add (local.get $v) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $x (i64.mul (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  ;; --------------------------------------------------------------------------
  ;; Xorshift32 PRNG step
  ;; --------------------------------------------------------------------------
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5)))
  )

  ;; --------------------------------------------------------------------------
  ;; Compute 4-bit Cohen-Sutherland outcode for point (x, y) against clip rect
  ;; --------------------------------------------------------------------------
  (func $outcode (param $x f64) (param $y f64) (param $xmin f64) (param $ymin f64) (param $xmax f64) (param $ymax f64) (result i32)
    (local $code i32)
    (local.set $code (i32.const 0))
    (if (f64.lt (local.get $x) (local.get $xmin))
      (then (local.set $code (i32.or (local.get $code) (global.get $OUT_LEFT))))
      (else
        (if (f64.gt (local.get $x) (local.get $xmax))
          (then (local.set $code (i32.or (local.get $code) (global.get $OUT_RIGHT))))
        )
      )
    )
    (if (f64.lt (local.get $y) (local.get $ymin))
      (then (local.set $code (i32.or (local.get $code) (global.get $OUT_BOTTOM))))
      (else
        (if (f64.gt (local.get $y) (local.get $ymax))
          (then (local.set $code (i32.or (local.get $code) (global.get $OUT_TOP))))
        )
      )
    )
    (local.get $code)
  )

  ;; --------------------------------------------------------------------------
  ;; Cohen-Sutherland 4-bit Outcode Line Clipper
  ;;   Returns: 0 = rejected, 1 = trivially accepted, 2 = clipped & accepted
  ;; --------------------------------------------------------------------------
  (func $clip_cohen_sutherland
    (param $in_ptr i32) (param $out_ptr i32)
    (param $xmin f64) (param $ymin f64) (param $xmax f64) (param $ymax f64)
    (result i32)
    (local $x0 f64) (local $y0 f64)
    (local $x1 f64) (local $y1 f64)
    (local $c0 i32) (local $c1 i32)
    (local $c_out i32)
    (local $x f64) (local $y f64)
    (local $dx f64) (local $dy f64)
    (local $clipped i32)
    (local $iter i32)

    (local.set $x0 (f64.load (local.get $in_ptr)))
    (local.set $y0 (f64.load offset=8 (local.get $in_ptr)))
    (local.set $x1 (f64.load offset=16 (local.get $in_ptr)))
    (local.set $y1 (f64.load offset=24 (local.get $in_ptr)))

    (local.set $c0 (call $outcode (local.get $x0) (local.get $y0) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))
    (local.set $c1 (call $outcode (local.get $x1) (local.get $y1) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))
    (local.set $clipped (i32.const 0))
    (local.set $iter (i32.const 0))

    (block $done
      (loop $loop
        ;; Trivial accept: both endpoints inside
        (if (i32.eqz (i32.or (local.get $c0) (local.get $c1)))
          (then
            (f64.store (local.get $out_ptr) (local.get $x0))
            (f64.store offset=8 (local.get $out_ptr) (local.get $y0))
            (f64.store offset=16 (local.get $out_ptr) (local.get $x1))
            (f64.store offset=24 (local.get $out_ptr) (local.get $y1))
            (return (select (i32.const 2) (i32.const 1) (local.get $clipped)))
          )
        )

        ;; Trivial reject: both endpoints share an outside half-plane
        (if (i32.ne (i32.and (local.get $c0) (local.get $c1)) (i32.const 0))
          (then (return (i32.const 0)))
        )

        ;; Safety bound against degenerate float rounding loops
        (br_if $done (i32.ge_u (local.get $iter) (i32.const 8)))
        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (local.set $clipped (i32.const 1))

        ;; Choose outside endpoint
        (local.set $c_out (select (local.get $c0) (local.get $c1) (local.get $c0)))
        (local.set $dx (f64.sub (local.get $x1) (local.get $x0)))
        (local.set $dy (f64.sub (local.get $y1) (local.get $y0)))

        (if (i32.and (local.get $c_out) (global.get $OUT_TOP))
          (then
            (local.set $y (local.get $ymax))
            (local.set $x
              (if (result f64) (f64.ne (local.get $dy) (f64.const 0.0))
                (then (f64.add (local.get $x0) (f64.div (f64.mul (local.get $dx) (f64.sub (local.get $ymax) (local.get $y0))) (local.get $dy))))
                (else (local.get $x0))
              )
            )
          )
          (else
            (if (i32.and (local.get $c_out) (global.get $OUT_BOTTOM))
              (then
                (local.set $y (local.get $ymin))
                (local.set $x
                  (if (result f64) (f64.ne (local.get $dy) (f64.const 0.0))
                    (then (f64.add (local.get $x0) (f64.div (f64.mul (local.get $dx) (f64.sub (local.get $ymin) (local.get $y0))) (local.get $dy))))
                    (else (local.get $x0))
                  )
                )
              )
              (else
                (if (i32.and (local.get $c_out) (global.get $OUT_RIGHT))
                  (then
                    (local.set $x (local.get $xmax))
                    (local.set $y
                      (if (result f64) (f64.ne (local.get $dx) (f64.const 0.0))
                        (then (f64.add (local.get $y0) (f64.div (f64.mul (local.get $dy) (f64.sub (local.get $xmax) (local.get $x0))) (local.get $dx))))
                        (else (local.get $y0))
                      )
                    )
                  )
                  (else
                    ;; OUT_LEFT
                    (local.set $x (local.get $xmin))
                    (local.set $y
                      (if (result f64) (f64.ne (local.get $dx) (f64.const 0.0))
                        (then (f64.add (local.get $y0) (f64.div (f64.mul (local.get $dy) (f64.sub (local.get $xmin) (local.get $x0))) (local.get $dx))))
                        (else (local.get $y0))
                      )
                    )
                  )
                )
              )
            )
          )
        )

        ;; Replace outside endpoint and recompute its 4-bit outcode
        (if (i32.eq (local.get $c_out) (local.get $c0))
          (then
            (local.set $x0 (local.get $x))
            (local.set $y0 (local.get $y))
            (local.set $c0 (call $outcode (local.get $x0) (local.get $y0) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))
          )
          (else
            (local.set $x1 (local.get $x))
            (local.set $y1 (local.get $y))
            (local.set $c1 (call $outcode (local.get $x1) (local.get $y1) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))
          )
        )

        (br $loop)
      )
    )
    (i32.const 0)
  )

  ;; --------------------------------------------------------------------------
  ;; Liang-Barsky parametric edge test: updates [t0, t1] in $LB_T_SLOT
  ;;   Returns 1 if segment remains potentially visible, 0 if rejected
  ;; --------------------------------------------------------------------------
  (func $lb_clip_edge (param $p f64) (param $q f64) (result i32)
    (local $t0 f64)
    (local $t1 f64)
    (local $r f64)

    (if (f64.eq (local.get $p) (f64.const 0.0))
      (then
        ;; Segment parallel to clip edge: reject iff outside (q < 0)
        (return (f64.ge (local.get $q) (f64.const 0.0)))
      )
    )

    (local.set $t0 (f64.load (global.get $LB_T_SLOT)))
    (local.set $t1 (f64.load offset=8 (global.get $LB_T_SLOT)))
    (local.set $r (f64.div (local.get $q) (local.get $p)))

    (if (f64.lt (local.get $p) (f64.const 0.0))
      (then
        ;; Potentially entering clip region
        (if (f64.gt (local.get $r) (local.get $t1))
          (then (return (i32.const 0)))
        )
        (if (f64.gt (local.get $r) (local.get $t0))
          (then (f64.store (global.get $LB_T_SLOT) (local.get $r)))
        )
      )
      (else
        ;; Potentially leaving clip region
        (if (f64.lt (local.get $r) (local.get $t0))
          (then (return (i32.const 0)))
        )
        (if (f64.lt (local.get $r) (local.get $t1))
          (then (f64.store offset=8 (global.get $LB_T_SLOT) (local.get $r)))
        )
      )
    )
    (i32.const 1)
  )

  ;; --------------------------------------------------------------------------
  ;; Hybrid 4-Bit Outcode + Parametric Liang-Barsky Line Clipper
  ;;   Uses fast Cohen-Sutherland outcode trivial accept/reject prefilter,
  ;;   then solves parametric [t0, t1] clipping directly in one pass.
  ;;   Returns: 0 = rejected, 1 = trivially accepted, 2 = clipped & accepted
  ;; --------------------------------------------------------------------------
  (func $clip_liang_barsky
    (param $in_ptr i32) (param $out_ptr i32)
    (param $xmin f64) (param $ymin f64) (param $xmax f64) (param $ymax f64)
    (result i32)
    (local $x0 f64) (local $y0 f64)
    (local $x1 f64) (local $y1 f64)
    (local $c0 i32) (local $c1 i32)
    (local $dx f64) (local $dy f64)
    (local $t0 f64) (local $t1 f64)

    (local.set $x0 (f64.load (local.get $in_ptr)))
    (local.set $y0 (f64.load offset=8 (local.get $in_ptr)))
    (local.set $x1 (f64.load offset=16 (local.get $in_ptr)))
    (local.set $y1 (f64.load offset=24 (local.get $in_ptr)))

    ;; Fast 4-bit outcode prefilter
    (local.set $c0 (call $outcode (local.get $x0) (local.get $y0) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))
    (local.set $c1 (call $outcode (local.get $x1) (local.get $y1) (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax)))

    (if (i32.eqz (i32.or (local.get $c0) (local.get $c1)))
      (then
        (f64.store (local.get $out_ptr) (local.get $x0))
        (f64.store offset=8 (local.get $out_ptr) (local.get $y0))
        (f64.store offset=16 (local.get $out_ptr) (local.get $x1))
        (f64.store offset=24 (local.get $out_ptr) (local.get $y1))
        (return (i32.const 1))
      )
    )
    (if (i32.ne (i32.and (local.get $c0) (local.get $c1)) (i32.const 0))
      (then (return (i32.const 0)))
    )

    ;; Parametric Liang-Barsky t0/t1 clipping
    (f64.store (global.get $LB_T_SLOT) (f64.const 0.0))
    (f64.store offset=8 (global.get $LB_T_SLOT) (f64.const 1.0))
    (local.set $dx (f64.sub (local.get $x1) (local.get $x0)))
    (local.set $dy (f64.sub (local.get $y1) (local.get $y0)))

    (if (i32.eqz (call $lb_clip_edge (f64.neg (local.get $dx)) (f64.sub (local.get $x0) (local.get $xmin))))
      (then (return (i32.const 0)))
    )
    (if (i32.eqz (call $lb_clip_edge (local.get $dx) (f64.sub (local.get $xmax) (local.get $x0))))
      (then (return (i32.const 0)))
    )
    (if (i32.eqz (call $lb_clip_edge (f64.neg (local.get $dy)) (f64.sub (local.get $y0) (local.get $ymin))))
      (then (return (i32.const 0)))
    )
    (if (i32.eqz (call $lb_clip_edge (local.get $dy) (f64.sub (local.get $ymax) (local.get $y0))))
      (then (return (i32.const 0)))
    )

    (local.set $t0 (f64.load (global.get $LB_T_SLOT)))
    (local.set $t1 (f64.load offset=8 (global.get $LB_T_SLOT)))

    (f64.store (local.get $out_ptr) (f64.add (local.get $x0) (f64.mul (local.get $t0) (local.get $dx))))
    (f64.store offset=8 (local.get $out_ptr) (f64.add (local.get $y0) (f64.mul (local.get $t0) (local.get $dy))))
    (f64.store offset=16 (local.get $out_ptr) (f64.add (local.get $x0) (f64.mul (local.get $t1) (local.get $dx))))
    (f64.store offset=24 (local.get $out_ptr) (f64.add (local.get $y0) (f64.mul (local.get $t1) (local.get $dy))))
    (i32.const 2)
  )

  ;; --------------------------------------------------------------------------
  ;; Helper to store one viewport rect [xmin, ymin, xmax, ymax] at index idx
  ;; --------------------------------------------------------------------------
  (func $set_viewport (param $idx i32) (param $xmin f64) (param $ymin f64) (param $xmax f64) (param $ymax f64)
    (local $p i32)
    (local.set $p (i32.add (global.get $VIEWPORTS) (i32.shl (local.get $idx) (i32.const 5))))
    (f64.store (local.get $p) (local.get $xmin))
    (f64.store offset=8 (local.get $p) (local.get $ymin))
    (f64.store offset=16 (local.get $p) (local.get $xmax))
    (f64.store offset=24 (local.get $p) (local.get $ymax))
  )

  ;; --------------------------------------------------------------------------
  ;; Populate 8 realistic 2D viewport tiles & clip windows
  ;; --------------------------------------------------------------------------
  (func $init_viewports
    ;; 0: Full standard canvas [-500, -500] .. [500, 500]
    (call $set_viewport (i32.const 0) (f64.const -500.0) (f64.const -500.0) (f64.const 500.0) (f64.const 500.0))
    ;; 1: Centered inset tile [-220, -180] .. [220, 180]
    (call $set_viewport (i32.const 1) (f64.const -220.0) (f64.const -180.0) (f64.const 220.0) (f64.const 180.0))
    ;; 2: Top-left quadrant [-640, 0] .. [0, 480]
    (call $set_viewport (i32.const 2) (f64.const -640.0) (f64.const 0.0) (f64.const 0.0) (f64.const 480.0))
    ;; 3: Bottom-right quadrant [0, -480] .. [640, 0]
    (call $set_viewport (i32.const 3) (f64.const 0.0) (f64.const -480.0) (f64.const 640.0) (f64.const 0.0))
    ;; 4: Narrow vertical strip [-45, -700] .. [45, 700]
    (call $set_viewport (i32.const 4) (f64.const -45.0) (f64.const -700.0) (f64.const 45.0) (f64.const 700.0))
    ;; 5: Narrow horizontal band [-700, -35] .. [700, 35]
    (call $set_viewport (i32.const 5) (f64.const -700.0) (f64.const -35.0) (f64.const 700.0) (f64.const 35.0))
    ;; 6: Shifted off-center UI scissor rect [120, 90] .. [410, 360]
    (call $set_viewport (i32.const 6) (f64.const 120.0) (f64.const 90.0) (f64.const 410.0) (f64.const 360.0))
    ;; 7: Small corner crop [-500, -500] .. [-150, -200]
    (call $set_viewport (i32.const 7) (f64.const -500.0) (f64.const -500.0) (f64.const -150.0) (f64.const -200.0))
  )

  ;; --------------------------------------------------------------------------
  ;; Generate 4096 diverse 2D vector-graphics line segments in $SEG_IN
  ;; Mixes starbursts, axis-aligned grids, diagonal hatching, short interior,
  ;; distant exterior, and pseudo-random crossing chords.
  ;; --------------------------------------------------------------------------
  (func $generate_scene (param $n i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local $p i32)
    (local $kind i32)
    (local $x0 f64) (local $y0 f64)
    (local $x1 f64) (local $y1 f64)
    (local $u f64) (local $v f64)

    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $kind (i32.and (local.get $i) (i32.const 7)))

        (if (i32.eq (local.get $kind) (i32.const 0))
          (then
            ;; Axis-aligned horizontal lines (tests dy == 0 parallel edges)
            (local.set $s (call $xorshift32 (local.get $s)))
            (local.set $y0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 1600.0)) (f64.const 800.0)))
            (local.set $y1 (local.get $y0))
            (local.set $x0 (f64.const -900.0))
            (local.set $x1 (f64.const 900.0))
          )
          (else
            (if (i32.eq (local.get $kind) (i32.const 1))
              (then
                ;; Axis-aligned vertical lines (tests dx == 0 parallel edges)
                (local.set $s (call $xorshift32 (local.get $s)))
                (local.set $x0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 1600.0)) (f64.const 800.0)))
                (local.set $x1 (local.get $x0))
                (local.set $y0 (f64.const -900.0))
                (local.set $y1 (f64.const 900.0))
              )
              (else
                (if (i32.eq (local.get $kind) (i32.const 2))
                  (then
                    ;; Short interior glyph strokes inside [-180, 180]^2
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $x0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 320.0)) (f64.const 160.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $y0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 320.0)) (f64.const 160.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $u (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 40.0)) (f64.const 20.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $v (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 40.0)) (f64.const 20.0)))
                    (local.set $x1 (f64.add (local.get $x0) (local.get $u)))
                    (local.set $y1 (f64.add (local.get $y0) (local.get $v)))
                  )
                  (else
                    ;; General crossing chords & starburst diagonals across [-1100, 1100]^2
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $x0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 2200.0)) (f64.const 1100.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $y0 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 2200.0)) (f64.const 1100.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $x1 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 2200.0)) (f64.const 1100.0)))
                    (local.set $s (call $xorshift32 (local.get $s)))
                    (local.set $y1 (f64.sub (f64.mul (f64.div (f64.convert_i32_u (i32.and (local.get $s) (i32.const 0xFFFF))) (f64.const 65535.0)) (f64.const 2200.0)) (f64.const 1100.0)))
                  )
                )
              )
            )
          )
        )

        (local.set $p (i32.add (global.get $SEG_IN) (i32.shl (local.get $i) (i32.const 5))))
        (f64.store (local.get $p) (local.get $x0))
        (f64.store offset=8 (local.get $p) (local.get $y0))
        (f64.store offset=16 (local.get $p) (local.get $x1))
        (f64.store offset=24 (local.get $p) (local.get $y1))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Run both clippers on all N segments for viewport vp_idx, cross-verify
  ;; agreement between Cohen-Sutherland and Liang-Barsky, and hash results
  ;; --------------------------------------------------------------------------
  (func $run_viewport_pass (param $vp_idx i32) (param $n i32) (param $acc i64) (result i64)
    (local $vp_ptr i32)
    (local $xmin f64) (local $ymin f64) (local $xmax f64) (local $ymax f64)
    (local $i i32)
    (local $in_p i32) (local $cs_p i32) (local $lb_p i32)
    (local $st_cs i32) (local $st_lb i32)
    (local $triv_acc i32) (local $clipped_acc i32) (local $rejected i32) (local $mismatches i32)
    (local $cx0 f64) (local $cy0 f64) (local $cx1 f64) (local $cy1 f64)
    (local $lx0 f64) (local $ly0 f64) (local $lx1 f64) (local $ly1 f64)
    (local $diff f64)
    (local $len_sum f64)
    (local $dx f64) (local $dy f64)

    (local.set $vp_ptr (i32.add (global.get $VIEWPORTS) (i32.shl (local.get $vp_idx) (i32.const 5))))
    (local.set $xmin (f64.load (local.get $vp_ptr)))
    (local.set $ymin (f64.load offset=8 (local.get $vp_ptr)))
    (local.set $xmax (f64.load offset=16 (local.get $vp_ptr)))
    (local.set $ymax (f64.load offset=24 (local.get $vp_ptr)))

    ;; Pass 1: Cohen-Sutherland batch clip
    (local.set $i (i32.const 0))
    (block $cs_done
      (loop $cs_loop
        (br_if $cs_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $in_p (i32.add (global.get $SEG_IN) (i32.shl (local.get $i) (i32.const 5))))
        (local.set $cs_p (i32.add (global.get $OUT_CS) (i32.shl (local.get $i) (i32.const 5))))
        (i32.store8
          (i32.add (global.get $ACC_CS) (local.get $i))
          (call $clip_cohen_sutherland (local.get $in_p) (local.get $cs_p)
                (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cs_loop)
      )
    )

    ;; Pass 2: Hybrid 4-bit outcode + Liang-Barsky batch clip
    (local.set $i (i32.const 0))
    (block $lb_done
      (loop $lb_loop
        (br_if $lb_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $in_p (i32.add (global.get $SEG_IN) (i32.shl (local.get $i) (i32.const 5))))
        (local.set $lb_p (i32.add (global.get $OUT_LB) (i32.shl (local.get $i) (i32.const 5))))
        (i32.store8
          (i32.add (global.get $ACC_LB) (local.get $i))
          (call $clip_liang_barsky (local.get $in_p) (local.get $lb_p)
                (local.get $xmin) (local.get $ymin) (local.get $xmax) (local.get $ymax))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lb_loop)
      )
    )

    ;; Pass 3: Cross-verify CS vs LB outputs and hash quantized clipped geometry
    (local.set $triv_acc (i32.const 0))
    (local.set $clipped_acc (i32.const 0))
    (local.set $rejected (i32.const 0))
    (local.set $mismatches (i32.const 0))
    (local.set $len_sum (f64.const 0.0))

    (local.set $i (i32.const 0))
    (block $v_done
      (loop $v_loop
        (br_if $v_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $st_cs (i32.load8_u (i32.add (global.get $ACC_CS) (local.get $i))))
        (local.set $st_lb (i32.load8_u (i32.add (global.get $ACC_LB) (local.get $i))))

        (if (i32.ne (local.get $st_cs) (local.get $st_lb))
          (then (local.set $mismatches (i32.add (local.get $mismatches) (i32.const 1))))
        )

        (if (i32.eqz (local.get $st_lb))
          (then (local.set $rejected (i32.add (local.get $rejected) (i32.const 1))))
          (else
            (if (i32.eq (local.get $st_lb) (i32.const 1))
              (then (local.set $triv_acc (i32.add (local.get $triv_acc) (i32.const 1))))
              (else (local.set $clipped_acc (i32.add (local.get $clipped_acc) (i32.const 1))))
            )

            (local.set $cs_p (i32.add (global.get $OUT_CS) (i32.shl (local.get $i) (i32.const 5))))
            (local.set $lb_p (i32.add (global.get $OUT_LB) (i32.shl (local.get $i) (i32.const 5))))
            (local.set $cx0 (f64.load (local.get $cs_p)))
            (local.set $cy0 (f64.load offset=8 (local.get $cs_p)))
            (local.set $cx1 (f64.load offset=16 (local.get $cs_p)))
            (local.set $cy1 (f64.load offset=24 (local.get $cs_p)))
            (local.set $lx0 (f64.load (local.get $lb_p)))
            (local.set $ly0 (f64.load offset=8 (local.get $lb_p)))
            (local.set $lx1 (f64.load offset=16 (local.get $lb_p)))
            (local.set $ly1 (f64.load offset=24 (local.get $lb_p)))

            ;; Verify CS and LB endpoints agree within 1e-6
            (local.set $diff
              (f64.add
                (f64.add (f64.abs (f64.sub (local.get $cx0) (local.get $lx0))) (f64.abs (f64.sub (local.get $cy0) (local.get $ly0))))
                (f64.add (f64.abs (f64.sub (local.get $cx1) (local.get $lx1))) (f64.abs (f64.sub (local.get $cy1) (local.get $ly1))))
              )
            )
            (if (f64.gt (local.get $diff) (f64.const 1.0e-6))
              (then (local.set $mismatches (i32.add (local.get $mismatches) (i32.const 1))))
            )

            ;; Accumulate visible length
            (local.set $dx (f64.sub (local.get $lx1) (local.get $lx0)))
            (local.set $dy (f64.sub (local.get $ly1) (local.get $ly0)))
            (local.set $len_sum (f64.add (local.get $len_sum) (f64.sqrt (f64.add (f64.mul (local.get $dx) (local.get $dx)) (f64.mul (local.get $dy) (local.get $dy))))))

            ;; Hash quantized fixed-point coordinates (1/65536 precision)
            (local.set $acc (call $mix64 (local.get $acc) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $lx0) (f64.const 65536.0))))))
            (local.set $acc (call $mix64 (local.get $acc) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $ly0) (f64.const 65536.0))))))
            (local.set $acc (call $mix64 (local.get $acc) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $lx1) (f64.const 65536.0))))))
            (local.set $acc (call $mix64 (local.get $acc) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $ly1) (f64.const 65536.0))))))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $v_loop)
      )
    )

    ;; Mix pass summary counts and total clipped length
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $triv_acc))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $clipped_acc))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $rejected))))
    (local.set $acc (call $mix64 (local.get $acc) (select (i64.const 0xC0DE0001) (i64.const 0xBAD0BAD0) (i32.eqz (local.get $mismatches)))))
    (call $mix64 (local.get $acc) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $len_sum) (f64.const 1024.0)))))
  )

  ;; --------------------------------------------------------------------------
  ;; Benchmark entry point: pure, idempotent, zero imports, returns u64
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $vp i32)

    (call $init_viewports)
    (call $generate_scene (i32.const 4096) (i32.const 0x243f6a88))

    (local.set $acc (i64.const 0x6a09e667f3bcc908))
    (local.set $vp (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $vp) (i32.const 8)))
        (local.set $acc (call $run_viewport_pass (local.get $vp) (i32.const 4096) (local.get $acc)))
        (local.set $vp (i32.add (local.get $vp) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $acc)
  )
)

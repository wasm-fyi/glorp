(module
  ;; ==========================================================================
  ;; cairo-path-tailcall-vm: Zero-stack-growth 2D path & clip bytecode VM
  ;;
  ;; Wasm 3.0 features exercised:
  ;;   - tail-call                 (return_call_indirect, return_call_ref, return_call)
  ;;   - typed-function-references ((ref $op_handler), typed table, return_call_ref)
  ;;   - multi-value               (transform, Liang-Barsky clip, Bezier split)
  ;;   - branch-hinting            (@metadata.code.branch_hint on hot/cold paths)
  ;;
  ;; Implements a Cairo-inspired fixed-point (Q16.16) 2D vector path bytecode
  ;; interpreter with affine CTM stack, nested clip-rect stack, adaptive
  ;; de Casteljau quadratic/cubic Bezier flattening, stroked segment expansion,
  ;; and 64x64 analytic subpixel scanline coverage rasterization (nonzero and
  ;; even-odd winding rules).
  ;; ==========================================================================

  ;; Typed opcode handler signature: (pc: i32, acc: i64) -> (acc: i64)
  (type $op_handler (func (param i32 i64) (result i64)))

  ;; Linear memory (4 pages = 256 KiB):
  ;;   0x0000..0x03FF : CTM & graphics state stack (16 frames x 32 bytes)
  ;;   0x0400..0x07FF : Clip rectangle stack (32 frames x 16 bytes)
  ;;   0x0800..0x1FFF : Curve subdivision stack (up to 128 curves x 48 bytes)
  ;;   0x2000..0x5FFF : 64x64 analytic cell-coverage buffer (4096 x i32 = 16 KiB)
  ;;   0x6000..0x60FF : Fixed-point cos/sin 16-entry Q16.16 LUT
  ;;   0x8000..0x3FFFF: Linear bytecode stream (word-aligned opcodes + Q16.16 args)
  (memory (export "memory") 4)

  ;; Q16.16 cos/sin table for 16 angles (0..15 * 22.5 deg) at 0x6000 (24576)
  ;; 16 cos values (64 bytes) followed by 16 sin values (64 bytes)
  (data (i32.const 24576)
    ;; cos(k * pi/8) * 65536
    "\00\00\01\00" "\1d\ec\00\00" "\04\b5\00\00" "\f8\61\00\00"
    "\00\00\00\00" "\08\9e\ff\ff" "\fc\4a\ff\ff" "\e3\13\ff\ff"
    "\00\00\ff\ff" "\e3\13\ff\ff" "\fc\4a\ff\ff" "\08\9e\ff\ff"
    "\00\00\00\00" "\f8\61\00\00" "\04\b5\00\00" "\1d\ec\00\00"
    ;; sin(k * pi/8) * 65536
    "\00\00\00\00" "\f8\61\00\00" "\04\b5\00\00" "\1d\ec\00\00"
    "\00\00\01\00" "\1d\ec\00\00" "\04\b5\00\00" "\f8\61\00\00"
    "\00\00\00\00" "\08\9e\ff\ff" "\fc\4a\ff\ff" "\e3\13\ff\ff"
    "\00\00\ff\ff" "\e3\13\ff\ff" "\fc\4a\ff\ff" "\08\9e\ff\ff"
  )

  ;; Typed dispatch table of 16 opcode handlers (Wasm 3.0 typed funcref table)
  (table $op_tbl 16 (ref $op_handler) (ref.func $op_halt))
  (elem (i32.const 0) (ref $op_handler)
    (ref.func $op_halt)         ;; 0: HALT
    (ref.func $op_move_to)      ;; 1: MOVE_TO(x, y)
    (ref.func $op_line_to)      ;; 2: LINE_TO(x, y)
    (ref.func $op_quad_to)      ;; 3: QUAD_TO(cx, cy, x, y)
    (ref.func $op_cubic_to)     ;; 4: CUBIC_TO(c1x, c1y, c2x, c2y, x, y)
    (ref.func $op_close_path)   ;; 5: CLOSE_PATH
    (ref.func $op_rect)         ;; 6: RECT(x, y, w, h)
    (ref.func $op_push_clip)    ;; 7: PUSH_CLIP(x0, y0, x1, y1)
    (ref.func $op_pop_clip)     ;; 8: POP_CLIP
    (ref.func $op_set_ctm)      ;; 9: SET_CTM(m00, m01, m10, m11, tx, ty)
    (ref.func $op_concat_ctm)   ;; 10: CONCAT_CTM(m00, m01, m10, m11, tx, ty)
    (ref.func $op_save)         ;; 11: SAVE
    (ref.func $op_restore)      ;; 12: RESTORE
    (ref.func $op_set_rule)     ;; 13: SET_RULE(fill_rule, stroke_hw)
    (ref.func $op_stroke_to)    ;; 14: STROKE_TO(x, y)
    (ref.func $op_resolve_tile) ;; 15: RESOLVE_TILE
  )

  ;; VM state globals (all reset at start of benchmark())
  (global $ctm_sp (mut i32) (i32.const 0))      ;; byte offset in [0x0000..0x03E0]
  (global $clip_sp (mut i32) (i32.const 1024))  ;; byte offset in [0x0400..0x07F0]
  (global $cur_x (mut i32) (i32.const 0))       ;; transformed current point X (Q16.16)
  (global $cur_y (mut i32) (i32.const 0))       ;; transformed current point Y (Q16.16)
  (global $sub_x (mut i32) (i32.const 0))       ;; transformed subpath start X (Q16.16)
  (global $sub_y (mut i32) (i32.const 0))       ;; transformed subpath start Y (Q16.16)
  (global $has_cur (mut i32) (i32.const 0))
  (global $edge_cnt (mut i32) (i32.const 0))
  (global $op_cnt (mut i32) (i32.const 0))
  (global $emit_ptr (mut i32) (i32.const 32768))

  ;; Constants
  (global $TILE_BASE i32 (i32.const 8192))      ;; 0x2000
  (global $CURVE_STK i32 (i32.const 2048))      ;; 0x0800
  (global $CODE_BASE i32 (i32.const 32768))     ;; 0x8000
  (global $LUT_COS i32 (i32.const 24576))       ;; 0x6000
  (global $LUT_SIN i32 (i32.const 24640))       ;; 0x6040

  ;; ==========================================================================
  ;; Fixed-point Q16.16 helpers
  ;; ==========================================================================
  (func $qmul (param $a i32) (param $b i32) (result i32)
    (i32.wrap_i64
      (i64.shr_s
        (i64.mul (i64.extend_i32_s (local.get $a)) (i64.extend_i32_s (local.get $b)))
        (i64.const 16)))
  )

  (func $iabs (param $x i32) (result i32)
    (local $m i32)
    (local.set $m (i32.shr_s (local.get $x) (i32.const 31)))
    (i32.sub (i32.xor (local.get $x) (local.get $m)) (local.get $m))
  )

  (func $imin (param $a i32) (param $b i32) (result i32)
    (select (local.get $a) (local.get $b) (i32.lt_s (local.get $a) (local.get $b)))
  )

  (func $imax (param $a i32) (param $b i32) (result i32)
    (select (local.get $a) (local.get $b) (i32.gt_s (local.get $a) (local.get $b)))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  ;; ==========================================================================
  ;; Multi-value 2D affine point transformation using active CTM
  ;; ==========================================================================
  (func $transform_pt (param $x i32) (param $y i32) (result i32 i32)
    (local $sp i32)
    (local $tx i32)
    (local $ty i32)
    (local.set $sp (global.get $ctm_sp))
    (local.set $tx
      (i32.add
        (i32.add
          (call $qmul (i32.load (local.get $sp)) (local.get $x))
          (call $qmul (i32.load (i32.add (local.get $sp) (i32.const 4))) (local.get $y)))
        (i32.load (i32.add (local.get $sp) (i32.const 16)))))
    (local.set $ty
      (i32.add
        (i32.add
          (call $qmul (i32.load (i32.add (local.get $sp) (i32.const 8))) (local.get $x))
          (call $qmul (i32.load (i32.add (local.get $sp) (i32.const 12))) (local.get $y)))
        (i32.load (i32.add (local.get $sp) (i32.const 20)))))
    (local.get $tx)
    (local.get $ty)
  )

  ;; ==========================================================================
  ;; Multi-value Liang-Barsky Y-clip against active clip rect
  ;; Returns (visible: i32, x0: i32, y0: i32, x1: i32, y1: i32)
  ;; ==========================================================================
  (func $clip_edge_y (param $x0 i32) (param $y0 i32) (param $x1 i32) (param $y1 i32)
    (result i32 i32 i32 i32 i32)
    (local $csp i32)
    (local $cy0 i32) (local $cy1 i32)
    (local $dy i64) (local $dx i64)
    (local $ny0 i32) (local $ny1 i32)
    (local $nx0 i32) (local $nx1 i32)

    ;; Reject horizontal edges immediately (zero winding contribution)
    (i32.eq (local.get $y0) (local.get $y1))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (return (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
      )
    )

    (local.set $csp (global.get $clip_sp))
    (local.set $cy0 (i32.load (i32.add (local.get $csp) (i32.const 4))))
    (local.set $cy1 (i32.load (i32.add (local.get $csp) (i32.const 12))))

    ;; Empty clip rect check
    (i32.ge_s (local.get $cy0) (local.get $cy1))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (return (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
      )
    )

    ;; Trivial Y reject
    (i32.or
      (i32.and (i32.le_s (local.get $y0) (local.get $cy0)) (i32.le_s (local.get $y1) (local.get $cy0)))
      (i32.and (i32.ge_s (local.get $y0) (local.get $cy1)) (i32.ge_s (local.get $y1) (local.get $cy1))))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (return (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0))
      )
    )

    (local.set $nx0 (local.get $x0))
    (local.set $ny0 (local.get $y0))
    (local.set $nx1 (local.get $x1))
    (local.set $ny1 (local.get $y1))
    (local.set $dx (i64.sub (i64.extend_i32_s (local.get $x1)) (i64.extend_i32_s (local.get $x0))))
    (local.set $dy (i64.sub (i64.extend_i32_s (local.get $y1)) (i64.extend_i32_s (local.get $y0))))

    ;; Clip start point against [cy0, cy1]
    (if (i32.lt_s (local.get $ny0) (local.get $cy0))
      (then
        (local.set $nx0
          (i32.add (local.get $x0)
            (i32.wrap_i64
              (i64.div_s
                (i64.mul (local.get $dx) (i64.sub (i64.extend_i32_s (local.get $cy0)) (i64.extend_i32_s (local.get $y0))))
                (local.get $dy)))))
        (local.set $ny0 (local.get $cy0))
      )
      (else
        (if (i32.gt_s (local.get $ny0) (local.get $cy1))
          (then
            (local.set $nx0
              (i32.add (local.get $x0)
                (i32.wrap_i64
                  (i64.div_s
                    (i64.mul (local.get $dx) (i64.sub (i64.extend_i32_s (local.get $cy1)) (i64.extend_i32_s (local.get $y0))))
                    (local.get $dy)))))
            (local.set $ny0 (local.get $cy1))
          )
        )
      )
    )

    ;; Clip end point against [cy0, cy1]
    (if (i32.lt_s (local.get $ny1) (local.get $cy0))
      (then
        (local.set $nx1
          (i32.add (local.get $x0)
            (i32.wrap_i64
              (i64.div_s
                (i64.mul (local.get $dx) (i64.sub (i64.extend_i32_s (local.get $cy0)) (i64.extend_i32_s (local.get $y0))))
                (local.get $dy)))))
        (local.set $ny1 (local.get $cy0))
      )
      (else
        (if (i32.gt_s (local.get $ny1) (local.get $cy1))
          (then
            (local.set $nx1
              (i32.add (local.get $x0)
                (i32.wrap_i64
                  (i64.div_s
                    (i64.mul (local.get $dx) (i64.sub (i64.extend_i32_s (local.get $cy1)) (i64.extend_i32_s (local.get $y0))))
                    (local.get $dy)))))
            (local.set $ny1 (local.get $cy1))
          )
        )
      )
    )

    (i32.const 1)
    (local.get $nx0)
    (local.get $ny0)
    (local.get $nx1)
    (local.get $ny1)
  )

  ;; ==========================================================================
  ;; Analytic subpixel scanline edge rasterizer into 64x64 tile buffer
  ;; ==========================================================================
  (func $raster_edge (param $x0 i32) (param $y0 i32) (param $x1 i32) (param $y1 i32)
    (local $vis i32)
    (local $dir i32)
    (local $tmp i32)
    (local $cx0 i32) (local $cx1 i32)
    (local $row i32) (local $row_end i32)
    (local $ry0 i32) (local $ry1 i32)
    (local $seg_y0 i32) (local $seg_y1 i32)
    (local $dy_row i32)
    (local $ymid i32) (local $xmid i32)
    (local $dx64 i64) (local $dy64 i64)
    (local $ix i32) (local $fx i32)
    (local $w0 i32) (local $w1 i32)
    (local $cell_ptr i32)

    ;; Clip edge in Y against active clip rect (multi-value return)
    (call $clip_edge_y (local.get $x0) (local.get $y0) (local.get $x1) (local.get $y1))
    (local.set $y1)
    (local.set $x1)
    (local.set $y0)
    (local.set $x0)
    (local.set $vis)

    (i32.eqz (local.get $vis))
    (@metadata.code.branch_hint "\00")
    (if (then (return)))

    (global.set $edge_cnt (i32.add (global.get $edge_cnt) (i32.const 1)))

    ;; Ensure y0 < y1 and record winding direction
    (if (i32.lt_s (local.get $y0) (local.get $y1))
      (then (local.set $dir (i32.const 1)))
      (else
        (local.set $dir (i32.const -1))
        (local.set $tmp (local.get $x0))
        (local.set $x0 (local.get $x1))
        (local.set $x1 (local.get $tmp))
        (local.set $tmp (local.get $y0))
        (local.set $y0 (local.get $y1))
        (local.set $y1 (local.get $tmp))
      )
    )

    (local.set $cx0 (i32.load (global.get $clip_sp)))
    (local.set $cx1 (i32.load (i32.add (global.get $clip_sp) (i32.const 8))))
    (if (i32.ge_s (local.get $cx0) (local.get $cx1)) (then (return)))

    (local.set $dx64 (i64.sub (i64.extend_i32_s (local.get $x1)) (i64.extend_i32_s (local.get $x0))))
    (local.set $dy64 (i64.sub (i64.extend_i32_s (local.get $y1)) (i64.extend_i32_s (local.get $y0))))
    (if (i64.eqz (local.get $dy64)) (then (return)))

    (local.set $row (call $imax (i32.const 0) (i32.shr_s (local.get $y0) (i32.const 16))))
    (local.set $row_end (call $imin (i32.const 63) (i32.shr_s (i32.sub (local.get $y1) (i32.const 1)) (i32.const 16))))

    (block $done
      (loop $scan
        (i32.gt_s (local.get $row) (local.get $row_end))
        (@metadata.code.branch_hint "\00")
        (br_if $done)

        (local.set $ry0 (i32.shl (local.get $row) (i32.const 16)))
        (local.set $ry1 (i32.add (local.get $ry0) (i32.const 65536)))
        (local.set $seg_y0 (call $imax (local.get $y0) (local.get $ry0)))
        (local.set $seg_y1 (call $imin (local.get $y1) (local.get $ry1)))
        (local.set $dy_row (i32.sub (local.get $seg_y1) (local.get $seg_y0)))

        (i32.gt_s (local.get $dy_row) (i32.const 0))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $ymid (i32.shr_s (i32.add (local.get $seg_y0) (local.get $seg_y1)) (i32.const 1)))
            (local.set $xmid
              (i32.add (local.get $x0)
                (i32.wrap_i64
                  (i64.div_s
                    (i64.mul (local.get $dx64) (i64.sub (i64.extend_i32_s (local.get $ymid)) (i64.extend_i32_s (local.get $y0))))
                    (local.get $dy64)))))

            ;; Horizontal clip semantics: left of cx0 contributes full winding at cx0, right of cx1 skipped
            (if (i32.lt_s (local.get $xmid) (local.get $cx0))
              (then (local.set $xmid (local.get $cx0)))
            )
            (i32.lt_s (local.get $xmid) (local.get $cx1))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (local.set $ix (i32.shr_s (local.get $xmid) (i32.const 16)))
                (if (i32.lt_s (local.get $ix) (i32.const 0))
                  (then
                    (local.set $ix (i32.const 0))
                    (local.set $fx (i32.const 0))
                  )
                  (else
                    (local.set $fx (i32.and (local.get $xmid) (i32.const 65535)))
                  )
                )
                (if (i32.lt_s (local.get $ix) (i32.const 64))
                  (then
                    ;; Analytic subpixel coverage split between pixel ix and ix+1
                    (local.set $w0 (i32.mul (local.get $dir) (i32.shr_s (i32.mul (local.get $dy_row) (i32.sub (i32.const 65536) (local.get $fx))) (i32.const 16))))
                    (local.set $w1 (i32.sub (i32.mul (local.get $dir) (local.get $dy_row)) (local.get $w0)))
                    (local.set $cell_ptr
                      (i32.add (global.get $TILE_BASE)
                        (i32.shl (i32.add (i32.shl (local.get $row) (i32.const 6)) (local.get $ix)) (i32.const 2))))
                    (i32.store (local.get $cell_ptr) (i32.add (i32.load (local.get $cell_ptr)) (local.get $w0)))
                    (if (i32.lt_s (local.get $ix) (i32.const 63))
                      (then
                        (i32.store (i32.add (local.get $cell_ptr) (i32.const 4))
                          (i32.add (i32.load (i32.add (local.get $cell_ptr) (i32.const 4))) (local.get $w1)))
                      )
                    )
                  )
                )
              )
            )
          )
        )

        (local.set $row (i32.add (local.get $row) (i32.const 1)))
        (br $scan)
      )
    )
  )

  ;; ==========================================================================
  ;; Multi-value quadratic Bezier de Casteljau midpoint split
  ;; Returns (m0x, m0y, mx, my, m1x, m1y)
  ;; ==========================================================================
  (func $split_quad
    (param $x0 i32) (param $y0 i32)
    (param $cx i32) (param $cy i32)
    (param $x1 i32) (param $y1 i32)
    (result i32 i32 i32 i32 i32 i32)
    (local $m0x i32) (local $m0y i32)
    (local $m1x i32) (local $m1y i32)
    (local $mx i32)  (local $my i32)
    (local.set $m0x (i32.shr_s (i32.add (local.get $x0) (local.get $cx)) (i32.const 1)))
    (local.set $m0y (i32.shr_s (i32.add (local.get $y0) (local.get $cy)) (i32.const 1)))
    (local.set $m1x (i32.shr_s (i32.add (local.get $cx) (local.get $x1)) (i32.const 1)))
    (local.set $m1y (i32.shr_s (i32.add (local.get $cy) (local.get $y1)) (i32.const 1)))
    (local.set $mx  (i32.shr_s (i32.add (local.get $m0x) (local.get $m1x)) (i32.const 1)))
    (local.set $my  (i32.shr_s (i32.add (local.get $m0y) (local.get $m1y)) (i32.const 1)))
    (local.get $m0x) (local.get $m0y)
    (local.get $mx)  (local.get $my)
    (local.get $m1x) (local.get $m1y)
  )

  ;; Flatten quadratic Bezier using explicit stack + flatness tolerance (0.25 px = 16384)
  (func $flatten_quad
    (param $x0 i32) (param $y0 i32)
    (param $cx i32) (param $cy i32)
    (param $x1 i32) (param $y1 i32)
    (local $sp i32)
    (local $ax i32) (local $ay i32)
    (local $bx i32) (local $by i32)
    (local $ex i32) (local $ey i32)
    (local $depth i32)
    (local $err i32)
    (local $m0x i32) (local $m0y i32)
    (local $mx i32)  (local $my i32)
    (local $m1x i32) (local $m1y i32)

    ;; Push initial curve frame (32 bytes: x0, y0, cx, cy, x1, y1, depth, pad)
    (local.set $sp (global.get $CURVE_STK))
    (i32.store (local.get $sp) (local.get $x0))
    (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $y0))
    (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $cx))
    (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $cy))
    (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $x1))
    (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $y1))
    (i32.store (i32.add (local.get $sp) (i32.const 24)) (i32.const 0))
    (local.set $sp (i32.add (local.get $sp) (i32.const 32)))

    (block $done
      (loop $lp
        (i32.le_u (local.get $sp) (global.get $CURVE_STK))
        (@metadata.code.branch_hint "\00")
        (br_if $done)

        (local.set $sp (i32.sub (local.get $sp) (i32.const 32)))
        (local.set $ax (i32.load (local.get $sp)))
        (local.set $ay (i32.load (i32.add (local.get $sp) (i32.const 4))))
        (local.set $bx (i32.load (i32.add (local.get $sp) (i32.const 8))))
        (local.set $by (i32.load (i32.add (local.get $sp) (i32.const 12))))
        (local.set $ex (i32.load (i32.add (local.get $sp) (i32.const 16))))
        (local.set $ey (i32.load (i32.add (local.get $sp) (i32.const 20))))
        (local.set $depth (i32.load (i32.add (local.get $sp) (i32.const 24))))

        ;; Flatness error = |ax - 2*bx + ex| + |ay - 2*by + ey|
        (local.set $err
          (i32.add
            (call $iabs (i32.sub (i32.add (local.get $ax) (local.get $ex)) (i32.shl (local.get $bx) (i32.const 1))))
            (call $iabs (i32.sub (i32.add (local.get $ay) (local.get $ey)) (i32.shl (local.get $by) (i32.const 1))))))

        (i32.or (i32.le_s (local.get $err) (i32.const 32768)) (i32.ge_u (local.get $depth) (i32.const 6)))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (call $raster_edge (local.get $ax) (local.get $ay) (local.get $ex) (local.get $ey))
          )
          (else
            (call $split_quad (local.get $ax) (local.get $ay) (local.get $bx) (local.get $by) (local.get $ex) (local.get $ey))
            (local.set $m1y) (local.set $m1x)
            (local.set $my)  (local.set $mx)
            (local.set $m0y) (local.set $m0x)

            ;; Push right half
            (i32.store (local.get $sp) (local.get $mx))
            (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $my))
            (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $m1x))
            (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $m1y))
            (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $ex))
            (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $ey))
            (i32.store (i32.add (local.get $sp) (i32.const 24)) (i32.add (local.get $depth) (i32.const 1)))
            (local.set $sp (i32.add (local.get $sp) (i32.const 32)))

            ;; Push left half
            (i32.store (local.get $sp) (local.get $ax))
            (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $ay))
            (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $m0x))
            (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $m0y))
            (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $mx))
            (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $my))
            (i32.store (i32.add (local.get $sp) (i32.const 24)) (i32.add (local.get $depth) (i32.const 1)))
            (local.set $sp (i32.add (local.get $sp) (i32.const 32)))
          )
        )
        (br $lp)
      )
    )
  )

  ;; Flatten cubic Bezier via degree-reduced midpoint de Casteljau stack
  (func $flatten_cubic
    (param $x0 i32) (param $y0 i32)
    (param $c1x i32) (param $c1y i32)
    (param $c2x i32) (param $c2y i32)
    (param $x3 i32) (param $y3 i32)
    (local $sp i32)
    (local $p0x i32) (local $p0y i32)
    (local $p1x i32) (local $p1y i32)
    (local $p2x i32) (local $p2y i32)
    (local $p3x i32) (local $p3y i32)
    (local $depth i32)
    (local $err1 i32) (local $err2 i32)
    (local $q0x i32) (local $q0y i32)
    (local $q1x i32) (local $q1y i32)
    (local $q2x i32) (local $q2y i32)
    (local $r0x i32) (local $r0y i32)
    (local $r1x i32) (local $r1y i32)
    (local $mx i32)  (local $my i32)

    ;; Frame size = 40 bytes (8 coords + depth + pad)
    (local.set $sp (global.get $CURVE_STK))
    (i32.store (local.get $sp) (local.get $x0))
    (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $y0))
    (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $c1x))
    (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $c1y))
    (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $c2x))
    (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $c2y))
    (i32.store (i32.add (local.get $sp) (i32.const 24)) (local.get $x3))
    (i32.store (i32.add (local.get $sp) (i32.const 28)) (local.get $y3))
    (i32.store (i32.add (local.get $sp) (i32.const 32)) (i32.const 0))
    (local.set $sp (i32.add (local.get $sp) (i32.const 40)))

    (block $done
      (loop $lp
        (i32.le_u (local.get $sp) (global.get $CURVE_STK))
        (@metadata.code.branch_hint "\00")
        (br_if $done)

        (local.set $sp (i32.sub (local.get $sp) (i32.const 40)))
        (local.set $p0x (i32.load (local.get $sp)))
        (local.set $p0y (i32.load (i32.add (local.get $sp) (i32.const 4))))
        (local.set $p1x (i32.load (i32.add (local.get $sp) (i32.const 8))))
        (local.set $p1y (i32.load (i32.add (local.get $sp) (i32.const 12))))
        (local.set $p2x (i32.load (i32.add (local.get $sp) (i32.const 16))))
        (local.set $p2y (i32.load (i32.add (local.get $sp) (i32.const 20))))
        (local.set $p3x (i32.load (i32.add (local.get $sp) (i32.const 24))))
        (local.set $p3y (i32.load (i32.add (local.get $sp) (i32.const 28))))
        (local.set $depth (i32.load (i32.add (local.get $sp) (i32.const 32))))

        ;; Wang/Hain cubic flatness bound
        (local.set $err1
          (i32.add
            (call $iabs (i32.sub (i32.add (local.get $p0x) (local.get $p2x)) (i32.shl (local.get $p1x) (i32.const 1))))
            (call $iabs (i32.sub (i32.add (local.get $p0y) (local.get $p2y)) (i32.shl (local.get $p1y) (i32.const 1))))))
        (local.set $err2
          (i32.add
            (call $iabs (i32.sub (i32.add (local.get $p1x) (local.get $p3x)) (i32.shl (local.get $p2x) (i32.const 1))))
            (call $iabs (i32.sub (i32.add (local.get $p1y) (local.get $p3y)) (i32.shl (local.get $p2y) (i32.const 1))))))

        (i32.or (i32.le_s (call $imax (local.get $err1) (local.get $err2)) (i32.const 32768)) (i32.ge_u (local.get $depth) (i32.const 6)))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (call $raster_edge (local.get $p0x) (local.get $p0y) (local.get $p3x) (local.get $p3y))
          )
          (else
            (local.set $q0x (i32.shr_s (i32.add (local.get $p0x) (local.get $p1x)) (i32.const 1)))
            (local.set $q0y (i32.shr_s (i32.add (local.get $p0y) (local.get $p1y)) (i32.const 1)))
            (local.set $q1x (i32.shr_s (i32.add (local.get $p1x) (local.get $p2x)) (i32.const 1)))
            (local.set $q1y (i32.shr_s (i32.add (local.get $p1y) (local.get $p2y)) (i32.const 1)))
            (local.set $q2x (i32.shr_s (i32.add (local.get $p2x) (local.get $p3x)) (i32.const 1)))
            (local.set $q2y (i32.shr_s (i32.add (local.get $p2y) (local.get $p3y)) (i32.const 1)))
            (local.set $r0x (i32.shr_s (i32.add (local.get $q0x) (local.get $q1x)) (i32.const 1)))
            (local.set $r0y (i32.shr_s (i32.add (local.get $q0y) (local.get $q1y)) (i32.const 1)))
            (local.set $r1x (i32.shr_s (i32.add (local.get $q1x) (local.get $q2x)) (i32.const 1)))
            (local.set $r1y (i32.shr_s (i32.add (local.get $q1y) (local.get $q2y)) (i32.const 1)))
            (local.set $mx  (i32.shr_s (i32.add (local.get $r0x) (local.get $r1x)) (i32.const 1)))
            (local.set $my  (i32.shr_s (i32.add (local.get $r0y) (local.get $r1y)) (i32.const 1)))

            ;; Push right half
            (i32.store (local.get $sp) (local.get $mx))
            (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $my))
            (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $r1x))
            (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $r1y))
            (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $q2x))
            (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $q2y))
            (i32.store (i32.add (local.get $sp) (i32.const 24)) (local.get $p3x))
            (i32.store (i32.add (local.get $sp) (i32.const 28)) (local.get $p3y))
            (i32.store (i32.add (local.get $sp) (i32.const 32)) (i32.add (local.get $depth) (i32.const 1)))
            (local.set $sp (i32.add (local.get $sp) (i32.const 40)))

            ;; Push left half
            (i32.store (local.get $sp) (local.get $p0x))
            (i32.store (i32.add (local.get $sp) (i32.const 4)) (local.get $p0y))
            (i32.store (i32.add (local.get $sp) (i32.const 8)) (local.get $q0x))
            (i32.store (i32.add (local.get $sp) (i32.const 12)) (local.get $q0y))
            (i32.store (i32.add (local.get $sp) (i32.const 16)) (local.get $r0x))
            (i32.store (i32.add (local.get $sp) (i32.const 20)) (local.get $r0y))
            (i32.store (i32.add (local.get $sp) (i32.const 24)) (local.get $mx))
            (i32.store (i32.add (local.get $sp) (i32.const 28)) (local.get $my))
            (i32.store (i32.add (local.get $sp) (i32.const 32)) (i32.add (local.get $depth) (i32.const 1)))
            (local.set $sp (i32.add (local.get $sp) (i32.const 40)))
          )
        )
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Tail-call VM opcode handlers (ZERO stack growth via return_call_indirect)
  ;; ==========================================================================

  ;; Helper tail-call dispatcher using typed function reference (return_call_ref)
  (func $dispatch_next (param $next_pc i32) (param $acc i64) (result i64)
    (local $op i32)
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (local.set $op (i32.and (i32.load (local.get $next_pc)) (i32.const 15)))
    (return_call_ref $op_handler
      (i32.add (local.get $next_pc) (i32.const 4))
      (local.get $acc)
      (table.get $op_tbl (local.get $op)))
  )

  ;; 0: OP_HALT -> finalize checksum
  (func $op_halt (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $h i64)
    (local.set $h (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $op_cnt))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (global.get $edge_cnt))))
    (local.get $h)
  )

  ;; 1: OP_MOVE_TO(x, y)
  (func $op_move_to (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $tx i32) (local $ty i32)
    (local $next i32)
    (call $transform_pt
      (i32.load (local.get $pc))
      (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $ty)
    (local.set $tx)
    (global.set $cur_x (local.get $tx))
    (global.set $cur_y (local.get $ty))
    (global.set $sub_x (local.get $tx))
    (global.set $sub_y (local.get $ty))
    (global.set $has_cur (i32.const 1))
    (local.set $next (i32.add (local.get $pc) (i32.const 8)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 2: OP_LINE_TO(x, y)
  (func $op_line_to (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $tx i32) (local $ty i32)
    (local $next i32)
    (call $transform_pt
      (i32.load (local.get $pc))
      (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $ty)
    (local.set $tx)
    (global.get $has_cur)
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (call $raster_edge (global.get $cur_x) (global.get $cur_y) (local.get $tx) (local.get $ty))
      )
      (else
        (global.set $sub_x (local.get $tx))
        (global.set $sub_y (local.get $ty))
        (global.set $has_cur (i32.const 1))
      )
    )
    (global.set $cur_x (local.get $tx))
    (global.set $cur_y (local.get $ty))
    (local.set $next (i32.add (local.get $pc) (i32.const 8)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 3: OP_QUAD_TO(cx, cy, x, y)
  (func $op_quad_to (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $tcx i32) (local $tcy i32)
    (local $tx i32)  (local $ty i32)
    (local $next i32)
    (call $transform_pt
      (i32.load (local.get $pc))
      (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $tcy) (local.set $tcx)
    (call $transform_pt
      (i32.load (i32.add (local.get $pc) (i32.const 8)))
      (i32.load (i32.add (local.get $pc) (i32.const 12))))
    (local.set $ty) (local.set $tx)
    (call $flatten_quad
      (global.get $cur_x) (global.get $cur_y)
      (local.get $tcx) (local.get $tcy)
      (local.get $tx) (local.get $ty))
    (global.set $cur_x (local.get $tx))
    (global.set $cur_y (local.get $ty))
    (local.set $next (i32.add (local.get $pc) (i32.const 16)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 4: OP_CUBIC_TO(c1x, c1y, c2x, c2y, x, y)
  (func $op_cubic_to (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $t1x i32) (local $t1y i32)
    (local $t2x i32) (local $t2y i32)
    (local $tx i32)  (local $ty i32)
    (local $next i32)
    (call $transform_pt
      (i32.load (local.get $pc))
      (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $t1y) (local.set $t1x)
    (call $transform_pt
      (i32.load (i32.add (local.get $pc) (i32.const 8)))
      (i32.load (i32.add (local.get $pc) (i32.const 12))))
    (local.set $t2y) (local.set $t2x)
    (call $transform_pt
      (i32.load (i32.add (local.get $pc) (i32.const 16)))
      (i32.load (i32.add (local.get $pc) (i32.const 20))))
    (local.set $ty) (local.set $tx)
    (call $flatten_cubic
      (global.get $cur_x) (global.get $cur_y)
      (local.get $t1x) (local.get $t1y)
      (local.get $t2x) (local.get $t2y)
      (local.get $tx) (local.get $ty))
    (global.set $cur_x (local.get $tx))
    (global.set $cur_y (local.get $ty))
    (local.set $next (i32.add (local.get $pc) (i32.const 24)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 5: OP_CLOSE_PATH
  (func $op_close_path (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (if (global.get $has_cur)
      (then
        (call $raster_edge (global.get $cur_x) (global.get $cur_y) (global.get $sub_x) (global.get $sub_y))
        (global.set $cur_x (global.get $sub_x))
        (global.set $cur_y (global.get $sub_y))
      )
    )
    (return_call $dispatch_next (local.get $pc) (local.get $acc))
  )

  ;; 6: OP_RECT(x, y, w, h)
  (func $op_rect (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $x i32) (local $y i32) (local $w i32) (local $h i32)
    (local $p0x i32) (local $p0y i32)
    (local $p1x i32) (local $p1y i32)
    (local $p2x i32) (local $p2y i32)
    (local $p3x i32) (local $p3y i32)
    (local $next i32)
    (local.set $x (i32.load (local.get $pc)))
    (local.set $y (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $w (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $h (i32.load (i32.add (local.get $pc) (i32.const 12))))

    (call $transform_pt (local.get $x) (local.get $y))
    (local.set $p0y) (local.set $p0x)
    (call $transform_pt (i32.add (local.get $x) (local.get $w)) (local.get $y))
    (local.set $p1y) (local.set $p1x)
    (call $transform_pt (i32.add (local.get $x) (local.get $w)) (i32.add (local.get $y) (local.get $h)))
    (local.set $p2y) (local.set $p2x)
    (call $transform_pt (local.get $x) (i32.add (local.get $y) (local.get $h)))
    (local.set $p3y) (local.set $p3x)

    (call $raster_edge (local.get $p0x) (local.get $p0y) (local.get $p1x) (local.get $p1y))
    (call $raster_edge (local.get $p1x) (local.get $p1y) (local.get $p2x) (local.get $p2y))
    (call $raster_edge (local.get $p2x) (local.get $p2y) (local.get $p3x) (local.get $p3y))
    (call $raster_edge (local.get $p3x) (local.get $p3y) (local.get $p0x) (local.get $p0y))

    (global.set $cur_x (local.get $p0x))
    (global.set $cur_y (local.get $p0y))
    (global.set $sub_x (local.get $p0x))
    (global.set $sub_y (local.get $p0y))
    (global.set $has_cur (i32.const 1))

    (local.set $next (i32.add (local.get $pc) (i32.const 16)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 7: OP_PUSH_CLIP(x0, y0, x1, y1) -> intersect with top of clip stack
  (func $op_push_clip (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $csp i32) (local $nsp i32)
    (local $x0 i32) (local $y0 i32) (local $x1 i32) (local $y1 i32)
    (local.set $csp (global.get $clip_sp))
    (local.set $x0 (call $imax (i32.load (local.get $csp)) (i32.load (local.get $pc))))
    (local.set $y0 (call $imax (i32.load (i32.add (local.get $csp) (i32.const 4))) (i32.load (i32.add (local.get $pc) (i32.const 4)))))
    (local.set $x1 (call $imin (i32.load (i32.add (local.get $csp) (i32.const 8))) (i32.load (i32.add (local.get $pc) (i32.const 8)))))
    (local.set $y1 (call $imin (i32.load (i32.add (local.get $csp) (i32.const 12))) (i32.load (i32.add (local.get $pc) (i32.const 12)))))
    (local.set $nsp (i32.add (local.get $csp) (i32.const 16)))
    (if (i32.lt_u (local.get $nsp) (i32.const 2032))
      (then
        (i32.store (local.get $nsp) (local.get $x0))
        (i32.store (i32.add (local.get $nsp) (i32.const 4)) (local.get $y0))
        (i32.store (i32.add (local.get $nsp) (i32.const 8)) (local.get $x1))
        (i32.store (i32.add (local.get $nsp) (i32.const 12)) (local.get $y1))
        (global.set $clip_sp (local.get $nsp))
      )
    )
    (return_call $dispatch_next (i32.add (local.get $pc) (i32.const 16)) (local.get $acc))
  )

  ;; 8: OP_POP_CLIP
  (func $op_pop_clip (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (if (i32.gt_u (global.get $clip_sp) (i32.const 1024))
      (then (global.set $clip_sp (i32.sub (global.get $clip_sp) (i32.const 16))))
    )
    (return_call $dispatch_next (local.get $pc) (local.get $acc))
  )

  ;; 9: OP_SET_CTM(m00, m01, m10, m11, tx, ty)
  (func $op_set_ctm (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $sp i32)
    (local.set $sp (global.get $ctm_sp))
    (i32.store (local.get $sp) (i32.load (local.get $pc)))
    (i32.store (i32.add (local.get $sp) (i32.const 4)) (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (i32.store (i32.add (local.get $sp) (i32.const 8)) (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (i32.store (i32.add (local.get $sp) (i32.const 12)) (i32.load (i32.add (local.get $pc) (i32.const 12))))
    (i32.store (i32.add (local.get $sp) (i32.const 16)) (i32.load (i32.add (local.get $pc) (i32.const 16))))
    (i32.store (i32.add (local.get $sp) (i32.const 20)) (i32.load (i32.add (local.get $pc) (i32.const 20))))
    (return_call $dispatch_next (i32.add (local.get $pc) (i32.const 24)) (local.get $acc))
  )

  ;; 10: OP_CONCAT_CTM(b00, b01, b10, b11, btx, bty) -> CTM = CTM * B
  (func $op_concat_ctm (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $sp i32)
    (local $a00 i32) (local $a01 i32) (local $a10 i32) (local $a11 i32) (local $atx i32) (local $aty i32)
    (local $b00 i32) (local $b01 i32) (local $b10 i32) (local $b11 i32) (local $btx i32) (local $bty i32)
    (local.set $sp (global.get $ctm_sp))
    (local.set $a00 (i32.load (local.get $sp)))
    (local.set $a01 (i32.load (i32.add (local.get $sp) (i32.const 4))))
    (local.set $a10 (i32.load (i32.add (local.get $sp) (i32.const 8))))
    (local.set $a11 (i32.load (i32.add (local.get $sp) (i32.const 12))))
    (local.set $atx (i32.load (i32.add (local.get $sp) (i32.const 16))))
    (local.set $aty (i32.load (i32.add (local.get $sp) (i32.const 20))))
    (local.set $b00 (i32.load (local.get $pc)))
    (local.set $b01 (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $b10 (i32.load (i32.add (local.get $pc) (i32.const 8))))
    (local.set $b11 (i32.load (i32.add (local.get $pc) (i32.const 12))))
    (local.set $btx (i32.load (i32.add (local.get $pc) (i32.const 16))))
    (local.set $bty (i32.load (i32.add (local.get $pc) (i32.const 20))))

    (i32.store (local.get $sp)
      (i32.add (call $qmul (local.get $a00) (local.get $b00)) (call $qmul (local.get $a01) (local.get $b10))))
    (i32.store (i32.add (local.get $sp) (i32.const 4))
      (i32.add (call $qmul (local.get $a00) (local.get $b01)) (call $qmul (local.get $a01) (local.get $b11))))
    (i32.store (i32.add (local.get $sp) (i32.const 8))
      (i32.add (call $qmul (local.get $a10) (local.get $b00)) (call $qmul (local.get $a11) (local.get $b10))))
    (i32.store (i32.add (local.get $sp) (i32.const 12))
      (i32.add (call $qmul (local.get $a10) (local.get $b01)) (call $qmul (local.get $a11) (local.get $b11))))
    (i32.store (i32.add (local.get $sp) (i32.const 16))
      (i32.add (i32.add (call $qmul (local.get $a00) (local.get $btx)) (call $qmul (local.get $a01) (local.get $bty))) (local.get $atx)))
    (i32.store (i32.add (local.get $sp) (i32.const 20))
      (i32.add (i32.add (call $qmul (local.get $a10) (local.get $btx)) (call $qmul (local.get $a11) (local.get $bty))) (local.get $aty)))
    (return_call $dispatch_next (i32.add (local.get $pc) (i32.const 24)) (local.get $acc))
  )

  ;; 11: OP_SAVE -> duplicate top CTM/rule frame on state stack
  (func $op_save (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $sp i32) (local $nsp i32)
    (local.set $sp (global.get $ctm_sp))
    (local.set $nsp (i32.add (local.get $sp) (i32.const 32)))
    (if (i32.lt_u (local.get $nsp) (i32.const 992))
      (then
        (memory.copy (local.get $nsp) (local.get $sp) (i32.const 32))
        (global.set $ctm_sp (local.get $nsp))
      )
    )
    (return_call $dispatch_next (local.get $pc) (local.get $acc))
  )

  ;; 12: OP_RESTORE
  (func $op_restore (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (if (i32.ge_u (global.get $ctm_sp) (i32.const 32))
      (then (global.set $ctm_sp (i32.sub (global.get $ctm_sp) (i32.const 32))))
    )
    (return_call $dispatch_next (local.get $pc) (local.get $acc))
  )

  ;; 13: OP_SET_RULE(fill_rule, stroke_hw)
  (func $op_set_rule (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $sp i32)
    (local.set $sp (global.get $ctm_sp))
    (i32.store (i32.add (local.get $sp) (i32.const 24)) (i32.load (local.get $pc)))
    (i32.store (i32.add (local.get $sp) (i32.const 28)) (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (return_call $dispatch_next (i32.add (local.get $pc) (i32.const 8)) (local.get $acc))
  )

  ;; 14: OP_STROKE_TO(x, y) -> expands segment into stroked quad using integer normal
  (func $op_stroke_to (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $tx i32) (local $ty i32)
    (local $dx i32) (local $dy i32)
    (local $len i32) (local $hw i32)
    (local $nx i32) (local $ny i32)
    (local $ax i32) (local $ay i32)
    (local $bx i32) (local $by i32)
    (local $cx i32) (local $cy i32)
    (local $ex i32) (local $ey i32)
    (local $next i32)

    (call $transform_pt
      (i32.load (local.get $pc))
      (i32.load (i32.add (local.get $pc) (i32.const 4))))
    (local.set $ty) (local.set $tx)

    (local.set $dx (i32.sub (local.get $tx) (global.get $cur_x)))
    (local.set $dy (i32.sub (local.get $ty) (global.get $cur_y)))
    ;; Fast octogonal length approximation: max(|dx|,|dy|) + 3/8 * min(|dx|,|dy|)
    (local.set $len
      (i32.add
        (call $imax (call $iabs (local.get $dx)) (call $iabs (local.get $dy)))
        (i32.shr_s (i32.mul (call $imin (call $iabs (local.get $dx)) (call $iabs (local.get $dy))) (i32.const 3)) (i32.const 3))))
    (local.set $hw (i32.load (i32.add (global.get $ctm_sp) (i32.const 28))))

    (if (i32.gt_s (local.get $len) (i32.const 256))
      (then
        (local.set $nx
          (i32.wrap_i64
            (i64.div_s
              (i64.mul (i64.extend_i32_s (i32.sub (i32.const 0) (local.get $dy))) (i64.extend_i32_s (local.get $hw)))
              (i64.extend_i32_s (local.get $len)))))
        (local.set $ny
          (i32.wrap_i64
            (i64.div_s
              (i64.mul (i64.extend_i32_s (local.get $dx)) (i64.extend_i32_s (local.get $hw)))
              (i64.extend_i32_s (local.get $len)))))
        (local.set $ax (i32.add (global.get $cur_x) (local.get $nx)))
        (local.set $ay (i32.add (global.get $cur_y) (local.get $ny)))
        (local.set $bx (i32.add (local.get $tx) (local.get $nx)))
        (local.set $by (i32.add (local.get $ty) (local.get $ny)))
        (local.set $cx (i32.sub (local.get $tx) (local.get $nx)))
        (local.set $cy (i32.sub (local.get $ty) (local.get $ny)))
        (local.set $ex (i32.sub (global.get $cur_x) (local.get $nx)))
        (local.set $ey (i32.sub (global.get $cur_y) (local.get $ny)))

        (call $raster_edge (local.get $ax) (local.get $ay) (local.get $bx) (local.get $by))
        (call $raster_edge (local.get $bx) (local.get $by) (local.get $cx) (local.get $cy))
        (call $raster_edge (local.get $cx) (local.get $cy) (local.get $ex) (local.get $ey))
        (call $raster_edge (local.get $ex) (local.get $ey) (local.get $ax) (local.get $ay))
      )
    )

    (global.set $cur_x (local.get $tx))
    (global.set $cur_y (local.get $ty))
    (local.set $next (i32.add (local.get $pc) (i32.const 8)))
    (global.set $op_cnt (i32.add (global.get $op_cnt) (i32.const 1)))
    (return_call_indirect $op_tbl (type $op_handler)
      (i32.add (local.get $next) (i32.const 4))
      (local.get $acc)
      (i32.and (i32.load (local.get $next)) (i32.const 15)))
  )

  ;; 15: OP_RESOLVE_TILE -> prefix-sum scanlines, apply winding rule, hash & clear
  (func $op_resolve_tile (type $op_handler) (param $pc i32) (param $acc i64) (result i64)
    (local $row i32) (local $col i32)
    (local $ptr i32)
    (local $cover i32)
    (local $rule i32)
    (local $a i32) (local $pack i64)
    (local $h i64)

    (local.set $rule (i32.load (i32.add (global.get $ctm_sp) (i32.const 24))))
    (local.set $h (local.get $acc))
    (local.set $ptr (global.get $TILE_BASE))
    (local.set $row (i32.const 0))

    (loop $rows
      (local.set $cover (i32.const 0))
      (local.set $col (i32.const 0))
      (local.set $pack (i64.const 0))
      (loop $cols
        (local.set $cover (i32.add (local.get $cover) (i32.load (local.get $ptr))))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 4)))

        (local.set $a (i32.shr_u (call $iabs (local.get $cover)) (i32.const 8)))
        (local.get $rule)
        (@metadata.code.branch_hint "\00")
        (if
          (then
            ;; Even-odd triangle wave fold mod 512
            (local.set $a (i32.and (local.get $a) (i32.const 511)))
            (if (i32.gt_u (local.get $a) (i32.const 255))
              (then (local.set $a (i32.sub (i32.const 511) (local.get $a))))
            )
          )
          (else
            ;; Nonzero clamp [0..255]
            (if (i32.gt_u (local.get $a) (i32.const 255))
              (then (local.set $a (i32.const 255)))
            )
          )
        )

        (local.set $pack (i64.or (i64.shl (local.get $pack) (i64.const 8)) (i64.extend_i32_u (local.get $a))))
        (local.set $col (i32.add (local.get $col) (i32.const 1)))

        (i32.eqz (i32.and (local.get $col) (i32.const 7)))
        (@metadata.code.branch_hint "\00")
        (if
          (then
            (local.set $h (call $fnv_mix (local.get $h) (local.get $pack)))
            (local.set $pack (i64.const 0))
          )
        )

        (i32.lt_u (local.get $col) (i32.const 64))
        (@metadata.code.branch_hint "\01")
        (br_if $cols)
      )
      (local.set $row (i32.add (local.get $row) (i32.const 1)))
      (i32.lt_u (local.get $row) (i32.const 64))
      (@metadata.code.branch_hint "\01")
      (br_if $rows)
    )

    ;; Clear 64x64 coverage buffer for next layer
    (memory.fill (global.get $TILE_BASE) (i32.const 0) (i32.const 16384))
    (return_call $dispatch_next (local.get $pc) (local.get $h))
  )

  ;; ==========================================================================
  ;; Bytecode emitter helpers for deterministic multi-layer vector scenes
  ;; ==========================================================================
  (func $emit1 (param $w0 i32)
    (i32.store (global.get $emit_ptr) (local.get $w0))
    (global.set $emit_ptr (i32.add (global.get $emit_ptr) (i32.const 4)))
  )

  (func $emit3 (param $w0 i32) (param $w1 i32) (param $w2 i32)
    (local $p i32)
    (local.set $p (global.get $emit_ptr))
    (i32.store (local.get $p) (local.get $w0))
    (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $w1))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $w2))
    (global.set $emit_ptr (i32.add (local.get $p) (i32.const 12)))
  )

  (func $emit5 (param $w0 i32) (param $w1 i32) (param $w2 i32) (param $w3 i32) (param $w4 i32)
    (local $p i32)
    (local.set $p (global.get $emit_ptr))
    (i32.store (local.get $p) (local.get $w0))
    (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $w1))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $w2))
    (i32.store (i32.add (local.get $p) (i32.const 12)) (local.get $w3))
    (i32.store (i32.add (local.get $p) (i32.const 16)) (local.get $w4))
    (global.set $emit_ptr (i32.add (local.get $p) (i32.const 20)))
  )

  (func $emit7 (param $w0 i32) (param $w1 i32) (param $w2 i32) (param $w3 i32) (param $w4 i32) (param $w5 i32) (param $w6 i32)
    (local $p i32)
    (local.set $p (global.get $emit_ptr))
    (i32.store (local.get $p) (local.get $w0))
    (i32.store (i32.add (local.get $p) (i32.const 4)) (local.get $w1))
    (i32.store (i32.add (local.get $p) (i32.const 8)) (local.get $w2))
    (i32.store (i32.add (local.get $p) (i32.const 12)) (local.get $w3))
    (i32.store (i32.add (local.get $p) (i32.const 16)) (local.get $w4))
    (i32.store (i32.add (local.get $p) (i32.const 20)) (local.get $w5))
    (i32.store (i32.add (local.get $p) (i32.const 24)) (local.get $w6))
    (global.set $emit_ptr (i32.add (local.get $p) (i32.const 28)))
  )

  ;; Emit a rounded rectangle path using quadratic Bezier corners
  (func $emit_rounded_rect (param $x i32) (param $y i32) (param $w i32) (param $h i32) (param $r i32)
    (local $x1 i32) (local $y1 i32)
    (local.set $x1 (i32.add (local.get $x) (local.get $w)))
    (local.set $y1 (i32.add (local.get $y) (local.get $h)))
    (call $emit3 (i32.const 1) (i32.add (local.get $x) (local.get $r)) (local.get $y))
    (call $emit3 (i32.const 2) (i32.sub (local.get $x1) (local.get $r)) (local.get $y))
    (call $emit5 (i32.const 3) (local.get $x1) (local.get $y) (local.get $x1) (i32.add (local.get $y) (local.get $r)))
    (call $emit3 (i32.const 2) (local.get $x1) (i32.sub (local.get $y1) (local.get $r)))
    (call $emit5 (i32.const 3) (local.get $x1) (local.get $y1) (i32.sub (local.get $x1) (local.get $r)) (local.get $y1))
    (call $emit3 (i32.const 2) (i32.add (local.get $x) (local.get $r)) (local.get $y1))
    (call $emit5 (i32.const 3) (local.get $x) (local.get $y1) (local.get $x) (i32.sub (local.get $y1) (local.get $r)))
    (call $emit3 (i32.const 2) (local.get $x) (i32.add (local.get $y) (local.get $r)))
    (call $emit5 (i32.const 3) (local.get $x) (local.get $y) (i32.add (local.get $x) (local.get $r)) (local.get $y))
    (call $emit1 (i32.const 5))
  )

  ;; Emit an 8-point star polygon centered at (0, 0)
  (func $emit_star (param $r_out i32) (param $r_in i32)
    (local $k i32)
    (local $rad i32)
    (local $px i32) (local $py i32)
    (local.set $k (i32.const 0))
    (loop $verts
      (local.set $rad (select (local.get $r_in) (local.get $r_out) (i32.and (local.get $k) (i32.const 1))))
      (local.set $px (call $qmul (local.get $rad) (i32.load (i32.add (global.get $LUT_COS) (i32.shl (local.get $k) (i32.const 2))))))
      (local.set $py (call $qmul (local.get $rad) (i32.load (i32.add (global.get $LUT_SIN) (i32.shl (local.get $k) (i32.const 2))))))
      (call $emit3
        (select (i32.const 1) (i32.const 2) (i32.eqz (local.get $k)))
        (local.get $px) (local.get $py))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (i32.lt_u (local.get $k) (i32.const 16))
      (@metadata.code.branch_hint "\01")
      (br_if $verts)
    )
    (call $emit1 (i32.const 5))
  )

  ;; Emit all multi-layer vector scenes across 12 parametric animation frames
  (func $build_bytecode_program
    (local $f i32)
    (local $ang i32)
    (local $cs i32) (local $sn i32)
    (local $ox i32) (local $oy i32)
    (local $j i32)

    (global.set $emit_ptr (global.get $CODE_BASE))
    (local.set $f (i32.const 0))

    (loop $frames
      (local.set $ang (i32.and (local.get $f) (i32.const 15)))
      (local.set $cs (i32.load (i32.add (global.get $LUT_COS) (i32.shl (local.get $ang) (i32.const 2)))))
      (local.set $sn (i32.load (i32.add (global.get $LUT_SIN) (i32.shl (local.get $ang) (i32.const 2)))))
      (local.set $ox (i32.shl (i32.add (i32.const 28) (i32.and (local.get $f) (i32.const 7))) (i32.const 16)))
      (local.set $oy (i32.shl (i32.add (i32.const 28) (i32.shr_u (local.get $f) (i32.const 1))) (i32.const 16)))

      ;; ---- Layer 1: Nested clipped rounded UI cards (nonzero fill) ----
      (call $emit1 (i32.const 11)) ;; SAVE
      (call $emit3 (i32.const 13) (i32.const 0) (i32.const 98304)) ;; nonzero, hw=1.5px
      (call $emit5 (i32.const 7) (i32.const 262144) (i32.const 262144) (i32.const 3932160) (i32.const 3932160)) ;; PUSH_CLIP [4,4]-[60,60]
      (call $emit_rounded_rect (i32.const 393216) (i32.const 393216) (i32.const 3407872) (i32.const 3407872) (i32.const 524288))
      ;; Inner nested clip & fast rects
      (call $emit5 (i32.const 7)
        (i32.shl (i32.add (i32.const 8) (i32.and (local.get $f) (i32.const 3))) (i32.const 16))
        (i32.const 524288)
        (i32.const 3670016)
        (i32.const 3670016))
      (call $emit5 (i32.const 6) (i32.const 786432) (i32.const 786432) (i32.const 1572864) (i32.const 1048576))
      (call $emit5 (i32.const 6) (i32.const 1966080) (i32.const 1572864) (i32.const 1310720) (i32.const 1310720))
      (call $emit1 (i32.const 8))  ;; POP_CLIP
      (call $emit1 (i32.const 8))  ;; POP_CLIP
      (call $emit1 (i32.const 12)) ;; RESTORE
      (call $emit1 (i32.const 15)) ;; RESOLVE_TILE

      ;; ---- Layer 2: Rotated & skewed concentric stars (even-odd winding) ----
      (call $emit1 (i32.const 11)) ;; SAVE
      (call $emit3 (i32.const 13) (i32.const 1) (i32.const 65536)) ;; even-odd
      ;; Translate to center + rotate
      (call $emit7 (i32.const 9)
        (local.get $cs) (i32.sub (i32.const 0) (local.get $sn))
        (local.get $sn) (local.get $cs)
        (local.get $ox) (local.get $oy))
      ;; Slight scale/shear via CONCAT_CTM
      (call $emit7 (i32.const 10)
        (i32.const 62000) (i32.const 6553)
        (i32.const -4096) (i32.const 62000)
        (i32.const 0) (i32.const 0))
      (call $emit_star (i32.const 1703936) (i32.const 720896))
      (call $emit_star (i32.const 983040) (i32.const 393216))
      (call $emit1 (i32.const 12)) ;; RESTORE
      (call $emit1 (i32.const 15)) ;; RESOLVE_TILE

      ;; ---- Layer 3: Cubic Bezier typographic ribbon + stroked spline wave ----
      (call $emit1 (i32.const 11)) ;; SAVE
      (call $emit3 (i32.const 13) (i32.const 0) (i32.const 114688)) ;; nonzero, hw=1.75px
      (call $emit5 (i32.const 7) (i32.const 131072) (i32.const 131072) (i32.const 4063232) (i32.const 4063232))

      ;; Closed cubic S-glyph contour
      (call $emit3 (i32.const 1) (i32.const 655360) (i32.const 786432))
      (call $emit7 (i32.const 4)
        (i32.const 1966080) (i32.add (i32.const 131072) (i32.shl (local.get $f) (i32.const 15)))
        (i32.const 3538944) (i32.const 1572864)
        (i32.const 3145728) (i32.const 2097152))
      (call $emit7 (i32.const 4)
        (i32.const 2621440) (i32.const 2752512)
        (i32.const 917504)  (i32.const 2359296)
        (i32.const 786432)  (i32.const 3407872))
      (call $emit7 (i32.const 4)
        (i32.const 1835008) (i32.const 3932160)
        (i32.const 3407872) (i32.const 3276800)
        (i32.const 3670016) (i32.const 2621440))
      (call $emit7 (i32.const 4)
        (i32.const 2883584) (i32.const 1966080)
        (i32.const 1572864) (i32.const 1441792)
        (i32.const 655360)  (i32.const 786432))
      (call $emit1 (i32.const 5))

      ;; Multi-segment stroked polyline wave
      (call $emit3 (i32.const 1) (i32.const 262144) (i32.const 2097152))
      (local.set $j (i32.const 1))
      (loop $wave
        (call $emit3 (i32.const 14)
          (i32.shl (i32.mul (local.get $j) (i32.const 4)) (i32.const 16))
          (i32.add (i32.const 2097152)
            (call $qmul (i32.const 917504)
              (i32.load (i32.add (global.get $LUT_SIN) (i32.shl (i32.and (i32.add (local.get $j) (local.get $f)) (i32.const 15)) (i32.const 2)))))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (i32.lt_u (local.get $j) (i32.const 15))
        (@metadata.code.branch_hint "\01")
        (br_if $wave)
      )

      (call $emit1 (i32.const 8))  ;; POP_CLIP
      (call $emit1 (i32.const 12)) ;; RESTORE
      (call $emit1 (i32.const 15)) ;; RESOLVE_TILE

      (local.set $f (i32.add (local.get $f) (i32.const 1)))
      (i32.lt_u (local.get $f) (i32.const 16))
      (@metadata.code.branch_hint "\01")
      (br_if $frames)
    )

    ;; Terminate stream with OP_HALT
    (call $emit1 (i32.const 0))
  )

  ;; ==========================================================================
  ;; Pure, idempotent benchmark entry point
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    ;; Reset VM stacks, tile coverage buffer, and globals
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 24576))
    (global.set $ctm_sp (i32.const 0))
    (global.set $clip_sp (i32.const 1024))
    (global.set $cur_x (i32.const 0))
    (global.set $cur_y (i32.const 0))
    (global.set $sub_x (i32.const 0))
    (global.set $sub_y (i32.const 0))
    (global.set $has_cur (i32.const 0))
    (global.set $edge_cnt (i32.const 0))
    (global.set $op_cnt (i32.const 0))

    ;; Initialize root CTM to identity + default fill rule & stroke half-width
    (i32.store (i32.const 0) (i32.const 65536))  ;; m00 = 1.0
    (i32.store (i32.const 4) (i32.const 0))      ;; m01 = 0.0
    (i32.store (i32.const 8) (i32.const 0))      ;; m10 = 0.0
    (i32.store (i32.const 12) (i32.const 65536)) ;; m11 = 1.0
    (i32.store (i32.const 16) (i32.const 0))     ;; tx = 0.0
    (i32.store (i32.const 20) (i32.const 0))     ;; ty = 0.0
    (i32.store (i32.const 24) (i32.const 0))     ;; fill_rule = nonzero
    (i32.store (i32.const 28) (i32.const 65536)) ;; stroke_hw = 1.0px

    ;; Initialize root clip rect to full 64x64 tile: [0, 0, 64<<16, 64<<16]
    (i32.store (i32.const 1024) (i32.const 0))
    (i32.store (i32.const 1028) (i32.const 0))
    (i32.store (i32.const 1032) (i32.const 4194304))
    (i32.store (i32.const 1036) (i32.const 4194304))

    ;; Compile deterministic multi-frame vector path bytecode into linear memory
    (call $build_bytecode_program)

    ;; Launch tail-call VM (zero stack growth across entire execution)
    (return_call $dispatch_next (global.get $CODE_BASE) (i64.const 0xcbf29ce484222325))
  )
)

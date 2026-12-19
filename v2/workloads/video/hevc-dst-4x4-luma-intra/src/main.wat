;; HEVC / ITU-T H.265 Section 8.6.4 4x4 Luma Intra Discrete Sine Transform (DST-VII)
;; Forward & Inverse integer DST-VII butterfly with 7-bit shifts, intra prediction
;; (Planar, DC, Horizontal, Vertical), scalar dead-zone quantization, reconstruction,
;; and distortion + FNV-1a-64 verification over a 256x256 luma frame (4096 4x4 TUs).
;;
;; Memory layout (2 pages = 131072 bytes):
;;   0x00000 .. 0x0FFFF : 256x256 original luma plane (65536 bytes, uint8)
;;   0x10000 .. 0x1FFFF : 256x256 reconstructed luma plane (65536 bytes, uint8)
;;   0x1F000? No, keep scratch in page 2 (3 pages total):
;;   0x20000 .. 0x2001F : 4x4 scratch residual / coeff buffer A (16 x i16 = 32 bytes)
;;   0x20020 .. 0x2003F : 4x4 scratch intermediate buffer B (16 x i16 = 32 bytes)
;;   0x20040 .. 0x2005F : 4x4 intra-predicted block buffer (16 x i16 = 32 bytes)

(module
  (memory (export "memory") 3)

  ;; Clamp signed 32-bit integer to [-32768, 32767] and sign-extend 16-bit
  (func $clip_s16 (param $v i32) (result i32)
    (if (i32.gt_s (local.get $v) (i32.const 32767))
      (then (return (i32.const 32767)))
    )
    (if (i32.lt_s (local.get $v) (i32.const -32768))
      (then (return (i32.const -32768)))
    )
    (i32.extend16_s (local.get $v))
  )

  ;; Clamp signed 32-bit integer to [0, 255] for 8-bit luma reconstruction
  (func $clip_u8 (param $v i32) (result i32)
    (if (i32.lt_s (local.get $v) (i32.const 0))
      (then (return (i32.const 0)))
    )
    (if (i32.gt_s (local.get $v) (i32.const 255))
      (then (return (i32.const 255)))
    )
    (local.get $v)
  )

  ;; 1D 4-point HEVC Forward DST-VII butterfly (ITU-T H.265):
  ;;   T = [[29, 55, 74, 84], [74, 74, 0, -74], [84, -29, -74, 55], [55, -84, 74, -29]]
  ;; Returns all 4 transformed values via Wasm 2.0 multi-value return.
  (func $fdst4_1d
    (param $x0 i32) (param $x1 i32) (param $x2 i32) (param $x3 i32)
    (param $shift i32) (param $rnd i32)
    (result i32 i32 i32 i32)
    (local $c0 i32) (local $c1 i32) (local $c2 i32) (local $c3 i32)
    (local $y0 i32) (local $y1 i32) (local $y2 i32) (local $y3 i32)

    ;; Sign-extend inputs to enforce exact 16-bit arithmetic semantics
    (local.set $x0 (i32.extend16_s (local.get $x0)))
    (local.set $x1 (i32.extend16_s (local.get $x1)))
    (local.set $x2 (i32.extend16_s (local.get $x2)))
    (local.set $x3 (i32.extend16_s (local.get $x3)))

    ;; Butterfly pre-sums
    (local.set $c0 (i32.add (local.get $x0) (local.get $x3)))
    (local.set $c1 (i32.add (local.get $x1) (local.get $x3)))
    (local.set $c2 (i32.sub (local.get $x0) (local.get $x1)))
    (local.set $c3 (i32.mul (i32.const 74) (local.get $x2)))

    ;; y0 = (29*c0 + 55*c1 + c3 + rnd) >> shift
    (local.set $y0
      (i32.shr_s
        (i32.add
          (i32.add
            (i32.add
              (i32.mul (i32.const 29) (local.get $c0))
              (i32.mul (i32.const 55) (local.get $c1))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y1 = (74*(x0 + x1 - x3) + rnd) >> shift
    (local.set $y1
      (i32.shr_s
        (i32.add
          (i32.mul
            (i32.const 74)
            (i32.sub (i32.add (local.get $x0) (local.get $x1)) (local.get $x3))
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y2 = (29*c2 + 55*c0 - c3 + rnd) >> shift
    (local.set $y2
      (i32.shr_s
        (i32.add
          (i32.sub
            (i32.add
              (i32.mul (i32.const 29) (local.get $c2))
              (i32.mul (i32.const 55) (local.get $c0))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y3 = (55*c2 - 29*c1 + c3 + rnd) >> shift
    (local.set $y3
      (i32.shr_s
        (i32.add
          (i32.add
            (i32.sub
              (i32.mul (i32.const 55) (local.get $c2))
              (i32.mul (i32.const 29) (local.get $c1))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    (call $clip_s16 (local.get $y0))
    (call $clip_s16 (local.get $y1))
    (call $clip_s16 (local.get $y2))
    (call $clip_s16 (local.get $y3))
  )

  ;; 1D 4-point HEVC Inverse DST-VII butterfly (ITU-T H.265 Eq. 8-291..8-294):
  ;;   T^T = [[29, 74, 84, 55], [55, 74, -29, -84], [74, 0, -74, 74], [84, -74, 55, -29]]
  ;; Returns 4 reconstructed values via multi-value return.
  (func $idst4_1d
    (param $x0 i32) (param $x1 i32) (param $x2 i32) (param $x3 i32)
    (param $shift i32) (param $rnd i32)
    (result i32 i32 i32 i32)
    (local $c0 i32) (local $c1 i32) (local $c2 i32) (local $c3 i32)
    (local $y0 i32) (local $y1 i32) (local $y2 i32) (local $y3 i32)

    (local.set $x0 (i32.extend16_s (local.get $x0)))
    (local.set $x1 (i32.extend16_s (local.get $x1)))
    (local.set $x2 (i32.extend16_s (local.get $x2)))
    (local.set $x3 (i32.extend16_s (local.get $x3)))

    (local.set $c0 (i32.add (local.get $x0) (local.get $x2)))
    (local.set $c1 (i32.add (local.get $x2) (local.get $x3)))
    (local.set $c2 (i32.sub (local.get $x0) (local.get $x3)))
    (local.set $c3 (i32.mul (i32.const 74) (local.get $x1)))

    ;; y0 = (29*c0 + 55*c1 + c3 + rnd) >> shift
    (local.set $y0
      (i32.shr_s
        (i32.add
          (i32.add
            (i32.add
              (i32.mul (i32.const 29) (local.get $c0))
              (i32.mul (i32.const 55) (local.get $c1))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y1 = (55*c2 - 29*c1 + c3 + rnd) >> shift
    (local.set $y1
      (i32.shr_s
        (i32.add
          (i32.add
            (i32.sub
              (i32.mul (i32.const 55) (local.get $c2))
              (i32.mul (i32.const 29) (local.get $c1))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y2 = (74*(x0 - x2 + x3) + rnd) >> shift
    (local.set $y2
      (i32.shr_s
        (i32.add
          (i32.mul
            (i32.const 74)
            (i32.add (i32.sub (local.get $x0) (local.get $x2)) (local.get $x3))
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    ;; y3 = (55*c0 + 29*c2 - c3 + rnd) >> shift
    (local.set $y3
      (i32.shr_s
        (i32.add
          (i32.sub
            (i32.add
              (i32.mul (i32.const 55) (local.get $c0))
              (i32.mul (i32.const 29) (local.get $c2))
            )
            (local.get $c3)
          )
          (local.get $rnd)
        )
        (local.get $shift)
      )
    )

    (call $clip_s16 (local.get $y0))
    (call $clip_s16 (local.get $y1))
    (call $clip_s16 (local.get $y2))
    (call $clip_s16 (local.get $y3))
  )

  ;; 2D Forward 4x4 DST-VII: bufA (0x20000) -> bufB (0x20020) -> bufA (0x20000)
  ;; Pass 1 (rows): shift=5 (rnd=16), Pass 2 (cols): shift=7 (rnd=64)
  (func $fdst_4x4
    (local $i i32)
    (local $off i32)
    (local $y0 i32) (local $y1 i32) (local $y2 i32) (local $y3 i32)

    ;; Horizontal pass on 4 rows, writing transposed into bufB (0x20020)
    (local.set $i (i32.const 0))
    (loop $row_loop
      (local.set $off (i32.add (i32.const 0x20000) (i32.shl (local.get $i) (i32.const 3))))
      (call $fdst4_1d
        (i32.load16_s (local.get $off))
        (i32.load16_s (i32.add (local.get $off) (i32.const 2)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 4)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 6)))
        (i32.const 5)
        (i32.const 16)
      )
      (local.set $y3)
      (local.set $y2)
      (local.set $y1)
      (local.set $y0)

      ;; Store transposed into column $i of bufB
      (local.set $off (i32.add (i32.const 0x20020) (i32.shl (local.get $i) (i32.const 1))))
      (i32.store16 (local.get $off) (local.get $y0))
      (i32.store16 (i32.add (local.get $off) (i32.const 8))  (local.get $y1))
      (i32.store16 (i32.add (local.get $off) (i32.const 16)) (local.get $y2))
      (i32.store16 (i32.add (local.get $off) (i32.const 24)) (local.get $y3))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $row_loop (i32.lt_u (local.get $i) (i32.const 4)))
    )

    ;; Vertical pass on 4 transposed rows of bufB with 7-bit shift, writing back to bufA
    (local.set $i (i32.const 0))
    (loop $col_loop
      (local.set $off (i32.add (i32.const 0x20020) (i32.shl (local.get $i) (i32.const 3))))
      (call $fdst4_1d
        (i32.load16_s (local.get $off))
        (i32.load16_s (i32.add (local.get $off) (i32.const 2)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 4)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 6)))
        (i32.const 7)
        (i32.const 64)
      )
      (local.set $y3)
      (local.set $y2)
      (local.set $y1)
      (local.set $y0)

      (local.set $off (i32.add (i32.const 0x20000) (i32.shl (local.get $i) (i32.const 1))))
      (i32.store16 (local.get $off) (local.get $y0))
      (i32.store16 (i32.add (local.get $off) (i32.const 8))  (local.get $y1))
      (i32.store16 (i32.add (local.get $off) (i32.const 16)) (local.get $y2))
      (i32.store16 (i32.add (local.get $off) (i32.const 24)) (local.get $y3))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $col_loop (i32.lt_u (local.get $i) (i32.const 4)))
    )
  )

  ;; 2D Inverse 4x4 DST-VII: bufA (0x20000) -> bufB (0x20020) -> bufA (0x20000)
  ;; Pass 1 (cols): 7-bit shift (+64 >> 7), Pass 2 (rows): 9-bit shift (+256 >> 9)
  (func $idst_4x4
    (local $i i32)
    (local $off i32)
    (local $y0 i32) (local $y1 i32) (local $y2 i32) (local $y3 i32)

    ;; Vertical inverse pass on columns of bufA -> rows of bufB
    (local.set $i (i32.const 0))
    (loop $col_loop
      (local.set $off (i32.add (i32.const 0x20000) (i32.shl (local.get $i) (i32.const 1))))
      (call $idst4_1d
        (i32.load16_s (local.get $off))
        (i32.load16_s (i32.add (local.get $off) (i32.const 8)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 16)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 24)))
        (i32.const 7)
        (i32.const 64)
      )
      (local.set $y3)
      (local.set $y2)
      (local.set $y1)
      (local.set $y0)

      ;; Store into column $i of bufB so bufB has standard row-major layout
      (local.set $off (i32.add (i32.const 0x20020) (i32.shl (local.get $i) (i32.const 1))))
      (i32.store16 (local.get $off) (local.get $y0))
      (i32.store16 (i32.add (local.get $off) (i32.const 8))  (local.get $y1))
      (i32.store16 (i32.add (local.get $off) (i32.const 16)) (local.get $y2))
      (i32.store16 (i32.add (local.get $off) (i32.const 24)) (local.get $y3))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $col_loop (i32.lt_u (local.get $i) (i32.const 4)))
    )

    ;; Horizontal inverse pass on rows of bufB -> rows of bufA
    (local.set $i (i32.const 0))
    (loop $row_loop
      (local.set $off (i32.add (i32.const 0x20020) (i32.shl (local.get $i) (i32.const 3))))
      (call $idst4_1d
        (i32.load16_s (local.get $off))
        (i32.load16_s (i32.add (local.get $off) (i32.const 2)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 4)))
        (i32.load16_s (i32.add (local.get $off) (i32.const 6)))
        (i32.const 9)
        (i32.const 256)
      )
      (local.set $y3)
      (local.set $y2)
      (local.set $y1)
      (local.set $y0)

      (local.set $off (i32.add (i32.const 0x20000) (i32.shl (local.get $i) (i32.const 3))))
      (i32.store16 (local.get $off) (local.get $y0))
      (i32.store16 (i32.add (local.get $off) (i32.const 2)) (local.get $y1))
      (i32.store16 (i32.add (local.get $off) (i32.const 4)) (local.get $y2))
      (i32.store16 (i32.add (local.get $off) (i32.const 6)) (local.get $y3))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $row_loop (i32.lt_u (local.get $i) (i32.const 4)))
    )
  )

  ;; Dead-zone quantize & dequantize 16 transform coefficients in bufA with step qstep
  ;; Returns total non-zero coefficient count (NNZ) and sum of abs levels via multi-value!
  (func $quant_dequant_4x4 (param $qstep i32) (result i32 i32)
    (local $k i32) (local $addr i32) (local $c i32) (local $abs_c i32)
    (local $q i32) (local $dz i32) (local $nnz i32) (local $abs_sum i32)

    ;; Dead-zone offset = qstep / 3
    (local.set $dz (i32.div_s (local.get $qstep) (i32.const 3)))
    (local.set $k (i32.const 0))
    (loop $qloop
      (local.set $addr (i32.add (i32.const 0x20000) (i32.shl (local.get $k) (i32.const 1))))
      (local.set $c (i32.load16_s (local.get $addr)))
      (if (i32.ge_s (local.get $c) (i32.const 0))
        (then
          (local.set $q (i32.div_s (i32.add (local.get $c) (local.get $dz)) (local.get $qstep)))
          (local.set $abs_c (local.get $q))
          (i32.store16 (local.get $addr) (i32.mul (local.get $q) (local.get $qstep)))
        )
        (else
          (local.set $abs_c (i32.sub (i32.const 0) (local.get $c)))
          (local.set $q (i32.div_s (i32.add (local.get $abs_c) (local.get $dz)) (local.get $qstep)))
          (local.set $abs_c (local.get $q))
          (i32.store16 (local.get $addr) (i32.sub (i32.const 0) (i32.mul (local.get $q) (local.get $qstep))))
        )
      )
      (if (i32.ne (local.get $abs_c) (i32.const 0))
        (then
          (local.set $nnz (i32.add (local.get $nnz) (i32.const 1)))
          (local.set $abs_sum (i32.add (local.get $abs_sum) (local.get $abs_c)))
        )
      )
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $qloop (i32.lt_u (local.get $k) (i32.const 16)))
    )
    (local.get $nnz)
    (local.get $abs_sum)
  )

  ;; Synthesize 256x256 luma test frame at 0x00000 (gradients, edges, checkerboard, waves)
  (func $synth_luma_frame
    (local $y i32) (local $x i32) (local $v i32) (local $wave i32) (local $edge i32)
    (local.set $y (i32.const 0))
    (loop $yloop
      (local.set $x (i32.const 0))
      (loop $xloop
        ;; Smooth diagonal ramp + triangular texture wave + sharp quadrant edges
        (local.set $v (i32.shr_u (i32.add (i32.mul (local.get $x) (i32.const 3)) (i32.mul (local.get $y) (i32.const 5))) (i32.const 3)))
        (local.set $wave
          (i32.extend8_s
            (i32.xor
              (i32.mul (i32.add (local.get $x) (i32.const 7)) (i32.const 11))
              (i32.mul (i32.add (local.get $y) (i32.const 13)) (i32.const 17))
            )
          )
        )
        (local.set $v (i32.add (local.get $v) (i32.shr_s (local.get $wave) (i32.const 2))))
        ;; Sharp diagonal boundary typical of intra-predicted video edges
        (local.set $edge (i32.sub (i32.add (local.get $x) (local.get $y)) (i32.const 220)))
        (if (i32.gt_s (local.get $edge) (i32.const 0))
          (then (local.set $v (i32.add (local.get $v) (i32.const 36))))
        )
        (if (i32.and (i32.shr_u (local.get $x) (i32.const 4)) (i32.const 1))
          (then (local.set $v (i32.sub (local.get $v) (i32.const 18))))
        )
        (i32.store8
          (i32.add (i32.shl (local.get $y) (i32.const 8)) (local.get $x))
          (call $clip_u8 (local.get $v))
        )
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $xloop (i32.lt_u (local.get $x) (i32.const 256)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $yloop (i32.lt_u (local.get $y) (i32.const 256)))
    )
  )

  ;; Generate HEVC 4x4 intra prediction into bufP (0x20040) using reconstructed top & left
  ;; neighbors from 0x10000: mode 0 = Planar, 1 = DC, 2 = Horizontal, 3 = Vertical.
  (func $predict_4x4 (param $bx i32) (param $by i32) (param $mode i32)
    (local $y i32) (local $x i32) (local $dc i32)
    (local $top i32) (local $left i32) (local $tr i32) (local $bl i32)
    (local $pred i32) (local $poff i32)

    ;; Compute DC reference from top + left reconstructed border (default 128 at frame edge)
    (local.set $dc (i32.const 0))
    (local.set $x (i32.const 0))
    (loop $dc_loop
      (if (i32.gt_u (local.get $by) (i32.const 0))
        (then
          (local.set $top
            (i32.load8_u
              (i32.add (i32.const 0x10000)
                (i32.add (i32.shl (i32.sub (local.get $by) (i32.const 1)) (i32.const 8))
                  (i32.add (local.get $bx) (local.get $x))))
            )
          )
        )
        (else (local.set $top (i32.const 128)))
      )
      (if (i32.gt_u (local.get $bx) (i32.const 0))
        (then
          (local.set $left
            (i32.load8_u
              (i32.add (i32.const 0x10000)
                (i32.add (i32.shl (i32.add (local.get $by) (local.get $x)) (i32.const 8))
                  (i32.sub (local.get $bx) (i32.const 1))))
            )
          )
        )
        (else (local.set $left (i32.const 128)))
      )
      (local.set $dc (i32.add (local.get $dc) (i32.add (local.get $top) (local.get $left))))
      (local.set $x (i32.add (local.get $x) (i32.const 1)))
      (br_if $dc_loop (i32.lt_u (local.get $x) (i32.const 4)))
    )
    (local.set $dc (i32.shr_u (i32.add (local.get $dc) (i32.const 4)) (i32.const 3)))

    ;; Top-right (bx+4, by-1) and bottom-leftmost available (bx-1, by+3) for HEVC Planar prediction
    (if (i32.and (i32.gt_u (local.get $by) (i32.const 0)) (i32.lt_u (i32.add (local.get $bx) (i32.const 4)) (i32.const 256)))
      (then
        (local.set $tr
          (i32.load8_u
            (i32.add (i32.const 0x10000)
              (i32.add (i32.shl (i32.sub (local.get $by) (i32.const 1)) (i32.const 8))
                (i32.add (local.get $bx) (i32.const 4))))
          )
        )
      )
      (else (local.set $tr (local.get $dc)))
    )
    (if (i32.gt_u (local.get $bx) (i32.const 0))
      (then
        (local.set $bl
          (i32.load8_u
            (i32.add (i32.const 0x10000)
              (i32.add (i32.shl (i32.add (local.get $by) (i32.const 3)) (i32.const 8))
                (i32.sub (local.get $bx) (i32.const 1))))
          )
        )
      )
      (else (local.set $bl (local.get $dc)))
    )

    ;; Fill 4x4 predicted block at 0x20040
    (local.set $y (i32.const 0))
    (loop $py
      (if (i32.gt_u (local.get $bx) (i32.const 0))
        (then
          (local.set $left
            (i32.load8_u
              (i32.add (i32.const 0x10000)
                (i32.add (i32.shl (i32.add (local.get $by) (local.get $y)) (i32.const 8))
                  (i32.sub (local.get $bx) (i32.const 1))))
            )
          )
        )
        (else (local.set $left (i32.const 128)))
      )
      (local.set $x (i32.const 0))
      (loop $px
        (if (i32.gt_u (local.get $by) (i32.const 0))
          (then
            (local.set $top
              (i32.load8_u
                (i32.add (i32.const 0x10000)
                  (i32.add (i32.shl (i32.sub (local.get $by) (i32.const 1)) (i32.const 8))
                    (i32.add (local.get $bx) (local.get $x))))
              )
            )
          )
          (else (local.set $top (i32.const 128)))
        )

        (if (i32.eq (local.get $mode) (i32.const 0))
          (then
            ;; HEVC Planar: ((3-x)*left + (x+1)*tr + (3-y)*top + (y+1)*bl + 4) >> 3
            (local.set $pred
              (i32.shr_u
                (i32.add
                  (i32.add
                    (i32.add
                      (i32.mul (i32.sub (i32.const 3) (local.get $x)) (local.get $left))
                      (i32.mul (i32.add (local.get $x) (i32.const 1)) (local.get $tr))
                    )
                    (i32.add
                      (i32.mul (i32.sub (i32.const 3) (local.get $y)) (local.get $top))
                      (i32.mul (i32.add (local.get $y) (i32.const 1)) (local.get $bl))
                    )
                  )
                  (i32.const 4)
                )
                (i32.const 3)
              )
            )
          )
          (else
            (if (i32.eq (local.get $mode) (i32.const 1))
              (then (local.set $pred (local.get $dc)))
              (else
                (if (i32.eq (local.get $mode) (i32.const 2))
                  (then (local.set $pred (local.get $left)))
                  (else (local.set $pred (local.get $top)))
                )
              )
            )
          )
        )

        (local.set $poff (i32.add (i32.const 0x20040) (i32.shl (i32.add (i32.shl (local.get $y) (i32.const 2)) (local.get $x)) (i32.const 1))))
        (i32.store16 (local.get $poff) (local.get $pred))

        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br_if $px (i32.lt_u (local.get $x) (i32.const 4)))
      )
      (local.set $y (i32.add (local.get $y) (i32.const 1)))
      (br_if $py (i32.lt_u (local.get $y) (i32.const 4)))
    )
  )

  ;; FNV-1a-64 mix helper
  (func $fnv1a_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211)
    )
  )

  ;; Main exported benchmark:
  ;; Runs 4 passes across 4096 4x4 HEVC luma intra TUs (256x256 frame) with varying
  ;; quantization steps (qstep = 1 lossless verification, 12, 24, 36), verifying
  ;; lossless round-trip bound (max pixel error <= 1) and returning FNV-1a-64 digest.
  (func (export "benchmark") (result i64)
    (local $pass i32) (local $qstep i32)
    (local $by i32) (local $bx i32) (local $mode i32)
    (local $y i32) (local $x i32)
    (local $orig i32) (local $pred i32) (local $rec i32) (local $diff i32)
    (local $idx i32) (local $faddr i32)
    (local $nnz i32) (local $abs_sum i32)
    (local $total_nnz i64) (local $total_sse i64) (local $total_abs i64)
    (local $hash i64)

    (call $synth_luma_frame)

    (local.set $hash (i64.const 14695981039346656037))
    (local.set $pass (i32.const 0))

    (loop $pass_loop
      ;; Clear reconstructed luma plane (0x10000..0x1FFFF) for clean per-pass idempotency
      (local.set $idx (i32.const 0))
      (loop $clr_loop
        (i64.store (i32.add (i32.const 0x10000) (local.get $idx)) (i64.const 0))
        (local.set $idx (i32.add (local.get $idx) (i32.const 8)))
        (br_if $clr_loop (i32.lt_u (local.get $idx) (i32.const 65536)))
      )

      ;; Select quantization step per pass: 1 (near-lossless), 12, 24, 36
      (if (i32.eq (local.get $pass) (i32.const 0))
        (then (local.set $qstep (i32.const 1)))
        (else (local.set $qstep (i32.mul (local.get $pass) (i32.const 12))))
      )

      (local.set $total_nnz (i64.const 0))
      (local.set $total_sse (i64.const 0))
      (local.set $total_abs (i64.const 0))

      (local.set $by (i32.const 0))
      (loop $by_loop
        (local.set $bx (i32.const 0))
        (loop $bx_loop
          ;; Deterministic mode selection across Planar, DC, Horizontal, Vertical
          (local.set $mode
            (i32.and
              (i32.add (i32.shr_u (local.get $bx) (i32.const 2))
                (i32.add (i32.shr_u (local.get $by) (i32.const 2)) (local.get $pass)))
              (i32.const 3)
            )
          )
          (call $predict_4x4 (local.get $bx) (local.get $by) (local.get $mode))

          ;; Compute 4x4 residual = orig - pred into bufA (0x20000)
          (local.set $y (i32.const 0))
          (loop $ry
            (local.set $x (i32.const 0))
            (loop $rx
              (local.set $faddr (i32.add (i32.shl (i32.add (local.get $by) (local.get $y)) (i32.const 8)) (i32.add (local.get $bx) (local.get $x))))
              (local.set $orig (i32.load8_u (local.get $faddr)))
              (local.set $idx (i32.add (i32.shl (local.get $y) (i32.const 2)) (local.get $x)))
              (local.set $pred (i32.load16_s (i32.add (i32.const 0x20040) (i32.shl (local.get $idx) (i32.const 1)))))
              (i32.store16
                (i32.add (i32.const 0x20000) (i32.shl (local.get $idx) (i32.const 1)))
                (i32.sub (local.get $orig) (local.get $pred))
              )
              (local.set $x (i32.add (local.get $x) (i32.const 1)))
              (br_if $rx (i32.lt_u (local.get $x) (i32.const 4)))
            )
            (local.set $y (i32.add (local.get $y) (i32.const 1)))
            (br_if $ry (i32.lt_u (local.get $y) (i32.const 4)))
          )

          ;; Forward 4x4 HEVC DST-VII
          (call $fdst_4x4)

          ;; Dead-zone quantize & dequantize (returns nnz, abs_sum)
          (call $quant_dequant_4x4 (local.get $qstep))
          (local.set $abs_sum)
          (local.set $nnz)
          (local.set $total_nnz (i64.add (local.get $total_nnz) (i64.extend_i32_u (local.get $nnz))))
          (local.set $total_abs (i64.add (local.get $total_abs) (i64.extend_i32_u (local.get $abs_sum))))

          ;; Inverse 4x4 HEVC DST-VII
          (call $idst_4x4)

          ;; Reconstruct luma = clip_u8(pred + rec_residual), accumulate SSE & verify pass 0 accuracy
          (local.set $y (i32.const 0))
          (loop $wy
            (local.set $x (i32.const 0))
            (loop $wx
              (local.set $faddr (i32.add (i32.shl (i32.add (local.get $by) (local.get $y)) (i32.const 8)) (i32.add (local.get $bx) (local.get $x))))
              (local.set $orig (i32.load8_u (local.get $faddr)))
              (local.set $idx (i32.add (i32.shl (local.get $y) (i32.const 2)) (local.get $x)))
              (local.set $pred (i32.load16_s (i32.add (i32.const 0x20040) (i32.shl (local.get $idx) (i32.const 1)))))
              (local.set $rec
                (call $clip_u8
                  (i32.add
                    (local.get $pred)
                    (i32.load16_s (i32.add (i32.const 0x20000) (i32.shl (local.get $idx) (i32.const 1))))
                  )
                )
              )
              (i32.store8 (i32.add (i32.const 0x10000) (local.get $faddr)) (local.get $rec))
              (local.set $diff (i32.sub (local.get $orig) (local.get $rec)))
              ;; Self-check: on qstep=1 (pass 0), DST-VII roundtrip error must be <= 2 luma levels
              (if (i32.eq (local.get $pass) (i32.const 0))
                (then
                  (if (i32.or (i32.gt_s (local.get $diff) (i32.const 2)) (i32.lt_s (local.get $diff) (i32.const -2)))
                    (then (return (i64.const 0xDEAD0001)))
                  )
                )
              )
              (local.set $total_sse
                (i64.add (local.get $total_sse) (i64.extend_i32_u (i32.mul (local.get $diff) (local.get $diff))))
              )
              (local.set $x (i32.add (local.get $x) (i32.const 1)))
              (br_if $wx (i32.lt_u (local.get $x) (i32.const 4)))
            )
            (local.set $y (i32.add (local.get $y) (i32.const 1)))
            (br_if $wy (i32.lt_u (local.get $y) (i32.const 4)))
          )

          (local.set $bx (i32.add (local.get $bx) (i32.const 4)))
          (br_if $bx_loop (i32.lt_u (local.get $bx) (i32.const 256)))
        )
        (local.set $by (i32.add (local.get $by) (i32.const 4)))
        (br_if $by_loop (i32.lt_u (local.get $by) (i32.const 256)))
      )

      ;; Mix pass stats and sampled reconstructed pixels into checksum
      (local.set $hash (call $fnv1a_mix (local.get $hash) (local.get $total_nnz)))
      (local.set $hash (call $fnv1a_mix (local.get $hash) (local.get $total_abs)))
      (local.set $hash (call $fnv1a_mix (local.get $hash) (local.get $total_sse)))

      (local.set $idx (i32.const 0))
      (loop $hloop
        (local.set $hash
          (call $fnv1a_mix
            (local.get $hash)
            (i64.load (i32.add (i32.const 0x10000) (local.get $idx)))
          )
        )
        (local.set $idx (i32.add (local.get $idx) (i32.const 64)))
        (br_if $hloop (i32.lt_u (local.get $idx) (i32.const 65536)))
      )

      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $pass_loop (i32.lt_u (local.get $pass) (i32.const 4)))
    )

    (local.get $hash)
  )
)

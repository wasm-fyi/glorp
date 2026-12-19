(module
  ;; Primary 64-bit linear memory from Zig main module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (32 pages = 2 MiB) holding:
  ;;   [0x000000 .. 0x010000): CSR row_ptr (u32[])
  ;;   [0x010000 .. 0x050000): CSR col_idx (u32[])
  ;;   [0x050000 .. 0x0D0000): CSR values  (f64[])
  ;;   [0x0D0000 .. 0x0E0000): Inverse lumped Voronoi mass M^-1 (f64[])
  ;;   [0x0E0000 .. 0x160000): Solved RGBA gradient output archive (f32x4 per vertex)
  (memory $grad_slab i64 32)

  (global $ROW_PTR_OFF i64 (i64.const 0x000000))
  (global $COL_IDX_OFF i64 (i64.const 0x010000))
  (global $VAL_OFF     i64 (i64.const 0x050000))
  (global $INV_M_OFF   i64 (i64.const 0x0D0000))
  (global $RGBA_OFF    i64 (i64.const 0x0E0000))

  (func (export "grad_mem_reset")
    (memory.fill $grad_slab (i64.const 0) (i32.const 0) (i64.const 0x160000))
  )

  ;; Stage CSR cotangent Laplacian L and inverse Voronoi mass M^-1 into secondary memory64
  (func (export "grad_mem_upload_csr")
    (param $row_ptr_src i64)
    (param $col_idx_src i64)
    (param $val_src i64)
    (param $inv_m_src i64)
    (param $num_rows i64)
    (param $nnz i64)
    (memory.copy $grad_slab $m0
      (global.get $ROW_PTR_OFF)
      (local.get $row_ptr_src)
      (i64.shl (i64.add (local.get $num_rows) (i64.const 1)) (i64.const 2)))
    (memory.copy $grad_slab $m0
      (global.get $COL_IDX_OFF)
      (local.get $col_idx_src)
      (i64.shl (local.get $nnz) (i64.const 2)))
    (memory.copy $grad_slab $m0
      (global.get $VAL_OFF)
      (local.get $val_src)
      (i64.shl (local.get $nnz) (i64.const 3)))
    (memory.copy $grad_slab $m0
      (global.get $INV_M_OFF)
      (local.get $inv_m_src)
      (i64.shl (local.get $num_rows) (i64.const 3)))
  )

  ;; Tail-recursive CSR row SpMV for 4-channel vector field: y_ch[row] = sum_j L[row,j] * x_ch[j]
  ;; Uses 2-lane f64 relaxed-simd FMA across pairs of channels (R,G) and (B,H).
  (func $csr_spmv_row_tail
    (param $row i64)
    (param $num_rows i64)
    (param $x_ptr i64)
    (param $y_ptr i64)
    (local $beg i64)
    (local $end i64)
    (local $e i64)
    (local $col i64)
    (local $w v128)
    (local $acc01 v128)
    (local $acc23 v128)
    (local $xoff i64)
    (local $yoff i64)

    (if (i64.ge_u (local.get $row) (local.get $num_rows))
      (then (return))
    )

    (local.set $beg (i64.load32_u $grad_slab (i64.add (global.get $ROW_PTR_OFF) (i64.shl (local.get $row) (i64.const 2)))))
    (local.set $end (i64.load32_u $grad_slab (i64.add (global.get $ROW_PTR_OFF) (i64.shl (i64.add (local.get $row) (i64.const 1)) (i64.const 2)))))
    (local.set $e (local.get $beg))
    (local.set $acc01 (v128.const f64x2 0.0 0.0))
    (local.set $acc23 (v128.const f64x2 0.0 0.0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $e) (local.get $end)))
        (local.set $col (i64.load32_u $grad_slab (i64.add (global.get $COL_IDX_OFF) (i64.shl (local.get $e) (i64.const 2)))))
        (local.set $w (f64x2.splat (f64.load $grad_slab (i64.add (global.get $VAL_OFF) (i64.shl (local.get $e) (i64.const 3))))))
        ;; Each vertex stores 4 f64 channels (32 bytes)
        (local.set $xoff (i64.add (local.get $x_ptr) (i64.shl (local.get $col) (i64.const 5))))
        (local.set $acc01 (f64x2.relaxed_madd (local.get $w) (v128.load $m0 (local.get $xoff)) (local.get $acc01)))
        (local.set $acc23 (f64x2.relaxed_madd (local.get $w) (v128.load $m0 (i64.add (local.get $xoff) (i64.const 16))) (local.get $acc23)))
        (local.set $e (i64.add (local.get $e) (i64.const 1)))
        (br $lp)
      )
    )

    (local.set $yoff (i64.add (local.get $y_ptr) (i64.shl (local.get $row) (i64.const 5))))
    (v128.store $m0 (local.get $yoff) (local.get $acc01))
    (v128.store $m0 (i64.add (local.get $yoff) (i64.const 16)) (local.get $acc23))

    (return_call $csr_spmv_row_tail
      (i64.add (local.get $row) (i64.const 1))
      (local.get $num_rows)
      (local.get $x_ptr)
      (local.get $y_ptr))
  )

  ;; Apply Bi-Laplacian FEM operator: out = (L * M^-1 * L + pin_weight * P) * x
  (func (export "grad_mem_bilaplacian_apply")
    (param $num_rows i64)
    (param $x_ptr i64)
    (param $out_ptr i64)
    (param $tmp_ptr i64)
    (param $pin_ptr i64)
    (param $pin_weight f64)
    (local $i i64)
    (local $im v128)
    (local $toff i64)
    (local $xoff i64)
    (local $ooff i64)
    (local $pw v128)

    ;; Pass 1: tmp = L * x
    (call $csr_spmv_row_tail (i64.const 0) (local.get $num_rows) (local.get $x_ptr) (local.get $tmp_ptr))

    ;; Scale tmp by M^-1 stored in $grad_slab
    (local.set $i (i64.const 0))
    (block $done_scale
      (loop $lp_scale
        (br_if $done_scale (i64.ge_u (local.get $i) (local.get $num_rows)))
        (local.set $im (f64x2.splat (f64.load $grad_slab (i64.add (global.get $INV_M_OFF) (i64.shl (local.get $i) (i64.const 3))))))
        (local.set $toff (i64.add (local.get $tmp_ptr) (i64.shl (local.get $i) (i64.const 5))))
        (v128.store $m0 (local.get $toff) (f64x2.mul (v128.load $m0 (local.get $toff)) (local.get $im)))
        (v128.store $m0 (i64.add (local.get $toff) (i64.const 16)) (f64x2.mul (v128.load $m0 (i64.add (local.get $toff) (i64.const 16))) (local.get $im)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp_scale)
      )
    )

    ;; Pass 2: out = L * tmp (since L is symmetric)
    (call $csr_spmv_row_tail (i64.const 0) (local.get $num_rows) (local.get $tmp_ptr) (local.get $out_ptr))

    ;; Pass 3: add pinned handle stiffness out += pin_weight * pin_mask * x
    (local.set $pw (f64x2.splat (local.get $pin_weight)))
    (local.set $i (i64.const 0))
    (block $done_pin
      (loop $lp_pin
        (br_if $done_pin (i64.ge_u (local.get $i) (local.get $num_rows)))
        (if (i32.ne (i32.load8_u $m0 (i64.add (local.get $pin_ptr) (local.get $i))) (i32.const 0))
          (then
            (local.set $xoff (i64.add (local.get $x_ptr) (i64.shl (local.get $i) (i64.const 5))))
            (local.set $ooff (i64.add (local.get $out_ptr) (i64.shl (local.get $i) (i64.const 5))))
            (v128.store $m0 (local.get $ooff)
              (f64x2.relaxed_madd (local.get $pw) (v128.load $m0 (local.get $xoff)) (v128.load $m0 (local.get $ooff))))
            (v128.store $m0 (i64.add (local.get $ooff) (i64.const 16))
              (f64x2.relaxed_madd (local.get $pw) (v128.load $m0 (i64.add (local.get $xoff) (i64.const 16))) (v128.load $m0 (i64.add (local.get $ooff) (i64.const 16)))))
          )
        )
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp_pin)
      )
    )
  )

  ;; Archive solved f32x4 RGBA vertex gradients into $grad_slab and return quantized relaxed-SIMD norm
  (func (export "grad_mem_store_rgba")
    (param $slot i64)
    (param $src_ptr i64)
    (param $num_verts i64)
    (result i32)
    (local $dst i64)
    (local $bytes i64)
    (local $off i64)
    (local $v v128)
    (local $sum v128)
    (local $q v128)
    (local.set $dst (i64.add (global.get $RGBA_OFF) (i64.mul (local.get $slot) (i64.const 16384))))
    (local.set $bytes (i64.shl (local.get $num_verts) (i64.const 4)))
    (memory.copy $grad_slab $m0 (local.get $dst) (local.get $src_ptr) (local.get $bytes))

    (local.set $sum (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $off (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (local.get $bytes)))
        (local.set $v (v128.load $grad_slab (i64.add (local.get $dst) (local.get $off))))
        (local.set $sum (f32x4.relaxed_madd (local.get $v) (local.get $v) (local.get $sum)))
        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )
    (local.set $q (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (local.get $sum) (v128.const f32x4 100.0 100.0 100.0 100.0))))
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $q)) (i32x4.extract_lane 1 (local.get $q)))
      (i32.add (i32x4.extract_lane 2 (local.get $q)) (i32x4.extract_lane 3 (local.get $q))))
  )
)

(module
  ;; Memory 0: primary C++ wasm64 linear memory
  (import "env" "memory" (memory $m0 i64 1))

  ;; Auxiliary Memory 1 ($stvk_mem): 3 MiB (48 pages) sparse tangent stiffness CSR bank
  ;;   0x000000 .. 0x010000 : row_ptr[num_rows + 1] (i32)
  ;;   0x010000 .. 0x050000 : col_idx[nnz] (i32)
  ;;   0x050000 .. 0x2D0000 : 3x3 block values[nnz * 9] (f64 = 72 B/block, up to 36400 blocks)
  ;;   0x2D0000 .. 0x2D0040 : header (num_rows, nnz, spmv_calls, digest_acc)
  (memory $stvk_mem i64 48)

  (global $ROW_BASE i64 (i64.const 0x000000))
  (global $COL_BASE i64 (i64.const 0x010000))
  (global $VAL_BASE i64 (i64.const 0x050000))
  (global $HDR_BASE i64 (i64.const 0x2D0000))

  (func (export "stvk_mm_reset")
    (memory.fill $stvk_mem (i64.const 0) (i32.const 0) (i64.const 0x2D0040))
  )

  (func (export "stvk_mm_upload_csr")
    (param $num_rows i32)
    (param $nnz i32)
    (param $row_ptr_src i64)
    (param $col_idx_src i64)
    (param $val_src i64)
    (i32.store $stvk_mem (global.get $HDR_BASE) (local.get $num_rows))
    (i32.store $stvk_mem (i64.add (global.get $HDR_BASE) (i64.const 4)) (local.get $nnz))
    (memory.copy $stvk_mem $m0
      (global.get $ROW_BASE)
      (local.get $row_ptr_src)
      (i64.shl (i64.extend_i32_u (i32.add (local.get $num_rows) (i32.const 1))) (i64.const 2)))
    (memory.copy $stvk_mem $m0
      (global.get $COL_BASE)
      (local.get $col_idx_src)
      (i64.shl (i64.extend_i32_u (local.get $nnz)) (i64.const 2)))
    (memory.copy $stvk_mem $m0
      (global.get $VAL_BASE)
      (local.get $val_src)
      (i64.mul (i64.extend_i32_u (local.get $nnz)) (i64.const 72)))
  )

  ;; Zeroes all 3x3 block entries in $stvk_mem before element tangent assembly
  (func (export "stvk_mm_zero_blocks") (param $nnz i32)
    (memory.fill $stvk_mem
      (global.get $VAL_BASE)
      (i32.const 0)
      (i64.mul (i64.extend_i32_u (local.get $nnz)) (i64.const 72)))
  )

  ;; Accumulates a 3x3 block matrix contribution (9 f64s from Memory 0) into $stvk_mem block `blk_idx`
  (func (export "stvk_mm_add_block") (param $blk_idx i32) (param $src_k3x3 i64)
    (local $dst i64)
    (local $k i64)
    (local.set $dst
      (i64.add (global.get $VAL_BASE)
        (i64.mul (i64.extend_i32_u (local.get $blk_idx)) (i64.const 72))))
    (local.set $k (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $k) (i64.const 72)))
        (f64.store $stvk_mem
          (i64.add (local.get $dst) (local.get $k))
          (f64.add
            (f64.load $stvk_mem (i64.add (local.get $dst) (local.get $k)))
            (f64.load $m0 (i64.add (local.get $src_k3x3) (local.get $k)))))
        (local.set $k (i64.add (local.get $k) (i64.const 8)))
        (br $lp)))
  )

  ;; Reads a 3x3 diagonal block `blk_idx` from $stvk_mem to `dst_ptr` in Memory 0
  (func (export "stvk_mm_read_block") (param $blk_idx i32) (param $dst_ptr i64)
    (local $src i64)
    (local.set $src
      (i64.add (global.get $VAL_BASE)
        (i64.mul (i64.extend_i32_u (local.get $blk_idx)) (i64.const 72))))
    (memory.copy $m0 $stvk_mem (local.get $dst_ptr) (local.get $src) (i64.const 72))
  )

  ;; Executes 3x3-block CSR Sparse Matrix-Vector product y = K * x directly
  ;; reading K from Memory 1 ($stvk_mem) and x, y in Memory 0 ($m0),
  ;; with Dirichlet fixed-DOF masking via i64x2.relaxed_laneselect.
  (func (export "stvk_mm_spmv")
    (param $x_ptr i64)
    (param $y_ptr i64)
    (param $fixed_ptr i64)
    (local $num_rows i32)
    (local $r i32)
    (local $p_start i32)
    (local $p_end i32)
    (local $p i32)
    (local $c i32)
    (local $xp i64)
    (local $vp i64)
    (local $yp i64)
    (local $x0 f64) (local $x1 f64) (local $x2 f64)
    (local $s0 f64) (local $s1 f64) (local $s2 f64)
    (local $is_fixed i32)
    (local $mask v128)
    (local $v_zero v128)

    (local.set $num_rows (i32.load $stvk_mem (global.get $HDR_BASE)))
    (local.set $v_zero (f64x2.splat (f64.const 0.0)))

    (i64.store $stvk_mem (i64.add (global.get $HDR_BASE) (i64.const 8))
      (i64.add (i64.load $stvk_mem (i64.add (global.get $HDR_BASE) (i64.const 8))) (i64.const 1)))

    (local.set $r (i32.const 0))
    (block $rows_done
      (loop $row_lp
        (br_if $rows_done (i32.ge_u (local.get $r) (local.get $num_rows)))
        (local.set $is_fixed
          (i32.load8_u $m0 (i64.add (local.get $fixed_ptr) (i64.extend_i32_u (local.get $r)))))
        (local.set $yp (i64.add (local.get $y_ptr) (i64.mul (i64.extend_i32_u (local.get $r)) (i64.const 24))))

        (if (local.get $is_fixed)
          (then
            (f64.store $m0 (local.get $yp) (f64.load $m0 (i64.add (local.get $x_ptr) (i64.mul (i64.extend_i32_u (local.get $r)) (i64.const 24)))))
            (f64.store $m0 (i64.add (local.get $yp) (i64.const 8)) (f64.load $m0 (i64.add (local.get $x_ptr) (i64.add (i64.mul (i64.extend_i32_u (local.get $r)) (i64.const 24)) (i64.const 8)))))
            (f64.store $m0 (i64.add (local.get $yp) (i64.const 16)) (f64.load $m0 (i64.add (local.get $x_ptr) (i64.add (i64.mul (i64.extend_i32_u (local.get $r)) (i64.const 24)) (i64.const 16)))))
          )
          (else
            (local.set $p_start (i32.load $stvk_mem (i64.add (global.get $ROW_BASE) (i64.shl (i64.extend_i32_u (local.get $r)) (i64.const 2)))))
            (local.set $p_end (i32.load $stvk_mem (i64.add (global.get $ROW_BASE) (i64.shl (i64.extend_i32_u (i32.add (local.get $r) (i32.const 1))) (i64.const 2)))))
            (local.set $s0 (f64.const 0.0))
            (local.set $s1 (f64.const 0.0))
            (local.set $s2 (f64.const 0.0))
            (local.set $p (local.get $p_start))
            (block $cols_done
              (loop $col_lp
                (br_if $cols_done (i32.ge_u (local.get $p) (local.get $p_end)))
                (local.set $c (i32.load $stvk_mem (i64.add (global.get $COL_BASE) (i64.shl (i64.extend_i32_u (local.get $p)) (i64.const 2)))))
                (local.set $xp (i64.add (local.get $x_ptr) (i64.mul (i64.extend_i32_u (local.get $c)) (i64.const 24))))
                (local.set $vp (i64.add (global.get $VAL_BASE) (i64.mul (i64.extend_i32_u (local.get $p)) (i64.const 72))))

                ;; Mask fixed column entries with relaxed_laneselect when column node is Dirichlet-clamped
                (local.set $mask
                  (i64x2.splat
                    (i64.sub (i64.const 0)
                      (i64.extend_i32_u
                        (i32.eqz (i32.load8_u $m0 (i64.add (local.get $fixed_ptr) (i64.extend_i32_u (local.get $c)))))))))
                (local.set $x0
                  (f64x2.extract_lane 0
                    (i64x2.relaxed_laneselect
                      (f64x2.splat (f64.load $m0 (local.get $xp)))
                      (local.get $v_zero)
                      (local.get $mask))))
                (local.set $x1
                  (f64x2.extract_lane 0
                    (i64x2.relaxed_laneselect
                      (f64x2.splat (f64.load $m0 (i64.add (local.get $xp) (i64.const 8))))
                      (local.get $v_zero)
                      (local.get $mask))))
                (local.set $x2
                  (f64x2.extract_lane 0
                    (i64x2.relaxed_laneselect
                      (f64x2.splat (f64.load $m0 (i64.add (local.get $xp) (i64.const 16))))
                      (local.get $v_zero)
                      (local.get $mask))))

                (local.set $s0
                  (f64.add (local.get $s0)
                    (f64.add
                      (f64.mul (f64.load $stvk_mem (local.get $vp)) (local.get $x0))
                      (f64.add
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 8))) (local.get $x1))
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 16))) (local.get $x2))))))
                (local.set $s1
                  (f64.add (local.get $s1)
                    (f64.add
                      (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 24))) (local.get $x0))
                      (f64.add
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 32))) (local.get $x1))
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 40))) (local.get $x2))))))
                (local.set $s2
                  (f64.add (local.get $s2)
                    (f64.add
                      (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 48))) (local.get $x0))
                      (f64.add
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 56))) (local.get $x1))
                        (f64.mul (f64.load $stvk_mem (i64.add (local.get $vp) (i64.const 64))) (local.get $x2))))))
                (local.set $p (i32.add (local.get $p) (i32.const 1)))
                (br $col_lp)))
            (f64.store $m0 (local.get $yp) (local.get $s0))
            (f64.store $m0 (i64.add (local.get $yp) (i64.const 8)) (local.get $s1))
            (f64.store $m0 (i64.add (local.get $yp) (i64.const 16)) (local.get $s2))
          )
        )
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $row_lp)))
  )

  (func (export "stvk_mm_spmv_calls") (result i64)
    (i64.load $stvk_mem (i64.add (global.get $HDR_BASE) (i64.const 8)))
  )
)

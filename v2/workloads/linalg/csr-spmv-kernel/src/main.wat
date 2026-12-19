(module
  ;; ============================================================================
  ;; Compressed Sparse Row (CSR) SpMV Kernel — Handwritten WebAssembly 2.0 (WAT)
  ;;
  ;; Executes iterative sparse matrix-vector products y = A*x + beta*y over a
  ;; procedural 64x64 Q1 finite-element (9-point stencil + multi-point constraint
  ;; hub couplings) CSR graph with 3-tier row-length bucketing:
  ;;   - Short bucket  (len <= 6):  boundary & corner FEM nodes
  ;;   - Medium bucket (7..10):     standard interior 9-point Q1 stencil nodes
  ;;   - Long bucket   (len >= 11): multi-point constraint hub nodes (4-wide dual-v128)
  ;;
  ;; Actively exercises Wasm 2.0: simd128 (f64x2), bulk-memory (memory.fill/copy),
  ;; and multi-value function returns. Pure, zero-import, 100% idempotent.
  ;; ============================================================================

  ;; 16 pages = 1,048,576 bytes
  (memory 16)

  ;; Memory layout constants (all 16-byte aligned):
  ;;   GRID_W = 64, GRID_H = 64, N = 4096
  ;;   ROW_PTR_BASE      = 0x00000 (4097 * 4 = 16,388 B)
  ;;   BUCKET_SHORT_BASE = 0x05000 (4096 * 4 = 16,384 B)
  ;;   BUCKET_MED_BASE   = 0x09000 (4096 * 4 = 16,384 B)
  ;;   BUCKET_LONG_BASE  = 0x0D000 (4096 * 4 = 16,384 B)
  ;;   VEC_X_BASE        = 0x11000 (4096 * 8 = 32,768 B)
  ;;   VEC_Y_BASE        = 0x19000 (4096 * 8 = 32,768 B)
  ;;   VEC_YINIT_BASE    = 0x21000 (4096 * 8 = 32,768 B)
  ;;   COL_IDX_BASE      = 0x29000 (45056 * 4 = 180,224 B)
  ;;   VALUES_BASE       = 0x55000 (45056 * 8 = 360,448 B)

  ;; Helper: append one nonzero (col, val) at index $nnz, returning ($nnz + 1)
  (func $push_nz (param $nnz i32) (param $col i32) (param $val f64) (result i32)
    (i32.store
      (i32.add (i32.const 0x29000) (i32.shl (local.get $nnz) (i32.const 2)))
      (local.get $col))
    (f64.store
      (i32.add (i32.const 0x55000) (i32.shl (local.get $nnz) (i32.const 3)))
      (local.get $val))
    (i32.add (local.get $nnz) (i32.const 1))
  )

  ;; Build procedural 64x64 Q1 FEM CSR graph with heterogeneous row lengths and
  ;; classify every row into Short (<=6), Medium (7..10), or Long (>=11) buckets.
  ;; Multi-value return: (nnz, n_short, n_med, n_long)
  (func $build_fem_csr (result i32 i32 i32 i32)
    (local $ry i32)
    (local $rx i32)
    (local $row i32)
    (local $nnz i32)
    (local $row_start i32)
    (local $row_len i32)
    (local $n_short i32)
    (local $n_med i32)
    (local $n_long i32)
    (local $dy i32)
    (local $dx i32)
    (local $ny i32)
    (local $nx i32)
    (local $col i32)
    (local $val f64)
    (local $k i32)
    (local $hub_col i32)

    ;; Bulk-zero row_ptr and bucket buffers for strict call-to-call purity
    (memory.fill (i32.const 0x00000) (i32.const 0) (i32.const 0x11000))

    (local.set $nnz (i32.const 0))
    (local.set $n_short (i32.const 0))
    (local.set $n_med (i32.const 0))
    (local.set $n_long (i32.const 0))

    (local.set $ry (i32.const 0))
    (block $done_y
      (loop $loop_y
        (br_if $done_y (i32.ge_u (local.get $ry) (i32.const 64)))

        (local.set $rx (i32.const 0))
        (block $done_x
          (loop $loop_x
            (br_if $done_x (i32.ge_u (local.get $rx) (i32.const 64)))

            (local.set $row (i32.add (i32.shl (local.get $ry) (i32.const 6)) (local.get $rx)))
            (local.set $row_start (local.get $nnz))

            ;; Record row_ptr[row] = nnz
            (i32.store
              (i32.shl (local.get $row) (i32.const 2))
              (local.get $nnz))

            ;; 9-point Q1 finite-element stencil over (dy, dx) in [-1, 1] x [-1, 1]
            (local.set $dy (i32.const -1))
            (block $done_dy
              (loop $loop_dy
                (br_if $done_dy (i32.gt_s (local.get $dy) (i32.const 1)))
                (local.set $ny (i32.add (local.get $ry) (local.get $dy)))

                (if (i32.and
                      (i32.ge_s (local.get $ny) (i32.const 0))
                      (i32.lt_s (local.get $ny) (i32.const 64)))
                  (then
                    (local.set $dx (i32.const -1))
                    (block $done_dx
                      (loop $loop_dx
                        (br_if $done_dx (i32.gt_s (local.get $dx) (i32.const 1)))
                        (local.set $nx (i32.add (local.get $rx) (local.get $dx)))

                        (if (i32.and
                              (i32.ge_s (local.get $nx) (i32.const 0))
                              (i32.lt_s (local.get $nx) (i32.const 64)))
                          (then
                            (local.set $col (i32.add (i32.shl (local.get $ny) (i32.const 6)) (local.get $nx)))
                            (if (i32.and (i32.eqz (local.get $dx)) (i32.eqz (local.get $dy)))
                              (then
                                ;; Main diagonal: +8.0 + small anisotropic material variation
                                (local.set $val
                                  (f64.add
                                    (f64.const 8.0)
                                    (f64.mul
                                      (f64.convert_i32_u (i32.and (i32.add (local.get $rx) (local.get $ry)) (i32.const 7)))
                                      (f64.const 0.0625)))))
                              (else
                                (if (i32.or (i32.eqz (local.get $dx)) (i32.eqz (local.get $dy)))
                                  (then (local.set $val (f64.const -1.0)))     ;; axial stiffness
                                  (else (local.set $val (f64.const -0.5)))))) ;; diagonal bilinear coupling

                            (local.set $nnz (call $push_nz (local.get $nnz) (local.get $col) (local.get $val)))
                          ))

                        (local.set $dx (i32.add (local.get $dx) (i32.const 1)))
                        (br $loop_dx)
                      )
                    )
                  ))

                (local.set $dy (i32.add (local.get $dy) (i32.const 1)))
                (br $loop_dy)
              )
            )

            ;; Every 16th node acts as a multi-point constraint / mortar hub with 8 long-range couplings
            (if (i32.eqz (i32.and (local.get $row) (i32.const 15)))
              (then
                (local.set $k (i32.const 0))
                (block $done_hub
                  (loop $loop_hub
                    (br_if $done_hub (i32.ge_u (local.get $k) (i32.const 8)))
                    ;; Deterministic stride across mesh columns mod 4096
                    (local.set $hub_col
                      (i32.and
                        (i32.add
                          (i32.mul (local.get $row) (i32.const 3))
                          (i32.add (i32.mul (local.get $k) (i32.const 499)) (i32.const 97)))
                        (i32.const 4095)))
                    (local.set $val
                      (f64.mul
                        (f64.const -0.0625)
                        (f64.convert_i32_u (i32.add (i32.and (i32.add (local.get $row) (local.get $k)) (i32.const 3)) (i32.const 1)))))
                    (local.set $nnz (call $push_nz (local.get $nnz) (local.get $hub_col) (local.get $val)))
                    (local.set $k (i32.add (local.get $k) (i32.const 1)))
                    (br $loop_hub)
                  )
                )
              ))

            ;; Classify row into Short / Medium / Long bucket by row length
            (local.set $row_len (i32.sub (local.get $nnz) (local.get $row_start)))
            (if (i32.le_u (local.get $row_len) (i32.const 6))
              (then
                (i32.store
                  (i32.add (i32.const 0x05000) (i32.shl (local.get $n_short) (i32.const 2)))
                  (local.get $row))
                (local.set $n_short (i32.add (local.get $n_short) (i32.const 1))))
              (else
                (if (i32.le_u (local.get $row_len) (i32.const 10))
                  (then
                    (i32.store
                      (i32.add (i32.const 0x09000) (i32.shl (local.get $n_med) (i32.const 2)))
                      (local.get $row))
                    (local.set $n_med (i32.add (local.get $n_med) (i32.const 1))))
                  (else
                    (i32.store
                      (i32.add (i32.const 0x0D000) (i32.shl (local.get $n_long) (i32.const 2)))
                      (local.get $row))
                    (local.set $n_long (i32.add (local.get $n_long) (i32.const 1)))))))

            (local.set $rx (i32.add (local.get $rx) (i32.const 1)))
            (br $loop_x)
          )
        )

        (local.set $ry (i32.add (local.get $ry) (i32.const 1)))
        (br $loop_y)
      )
    )

    ;; Sentinel row_ptr[4096] = nnz
    (i32.store (i32.shl (i32.const 4096) (i32.const 2)) (local.get $nnz))

    ;; Multi-value return: (nnz, n_short, n_med, n_long)
    (local.get $nnz)
    (local.get $n_short)
    (local.get $n_med)
    (local.get $n_long)
  )

  ;; Initialize deterministic dense vectors x and y_init, then bulk-copy y_init -> y
  (func $init_vectors
    (local $i i32)
    (local $fi f64)
    (local $xv f64)
    (local $yv f64)

    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (i32.const 4096)))
        (local.set $fi (f64.convert_i32_u (local.get $i)))

        ;; x[i] = ((i * 37 + 13) & 255) / 256.0 - 0.5 + (i / 8192.0)
        (local.set $xv
          (f64.add
            (f64.sub
              (f64.mul
                (f64.convert_i32_u
                  (i32.and (i32.add (i32.mul (local.get $i) (i32.const 37)) (i32.const 13)) (i32.const 255)))
                (f64.const 0.00390625))
              (f64.const 0.5))
            (f64.mul (local.get $fi) (f64.const 0.0001220703125))))

        ;; y_init[i] = ((i * 53 + 7) & 127) / 128.0 - 0.25
        (local.set $yv
          (f64.sub
            (f64.mul
              (f64.convert_i32_u
                (i32.and (i32.add (i32.mul (local.get $i) (i32.const 53)) (i32.const 7)) (i32.const 127)))
              (f64.const 0.0078125))
            (f64.const 0.25)))

        (f64.store (i32.add (i32.const 0x11000) (i32.shl (local.get $i) (i32.const 3))) (local.get $xv))
        (f64.store (i32.add (i32.const 0x21000) (i32.shl (local.get $i) (i32.const 3))) (local.get $yv))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )

    ;; Bulk-memory copy y_init -> y (32,768 bytes)
    (memory.copy (i32.const 0x19000) (i32.const 0x21000) (i32.const 32768))
  )

  ;; SIMD128 (f64x2) CSR SpMV kernel for Short & Medium row buckets:
  ;;   y[r] = sum(A[r, c] * x[c]) + beta * y[r]
  ;; Multi-value return: (sum_y_sq, sum_y)
  (func $spmv_bucket_simd (param $bucket_base i32) (param $bucket_len i32) (param $beta f64) (result f64 f64)
    (local $bi i32)
    (local $row i32)
    (local $k i32)
    (local $end i32)
    (local $c0 i32)
    (local $c1 i32)
    (local $v_acc v128)
    (local $v_val v128)
    (local $v_x v128)
    (local $dot f64)
    (local $y_addr i32)
    (local $y_new f64)
    (local $norm_sq f64)
    (local $sum_y f64)

    (local.set $norm_sq (f64.const 0.0))
    (local.set $sum_y (f64.const 0.0))
    (local.set $bi (i32.const 0))

    (block $done_rows
      (loop $loop_rows
        (br_if $done_rows (i32.ge_u (local.get $bi) (local.get $bucket_len)))

        (local.set $row
          (i32.load (i32.add (local.get $bucket_base) (i32.shl (local.get $bi) (i32.const 2)))))
        (local.set $k   (i32.load (i32.shl (local.get $row) (i32.const 2))))
        (local.set $end (i32.load (i32.shl (i32.add (local.get $row) (i32.const 1)) (i32.const 2))))

        (local.set $v_acc (v128.const f64x2 0.0 0.0))

        ;; 2-wide SIMD128 f64x2 dot product over contiguous CSR values[k..k+2]
        (block $done_vec
          (loop $loop_vec
            (br_if $done_vec (i32.gt_u (i32.add (local.get $k) (i32.const 2)) (local.get $end)))

            (local.set $v_val
              (v128.load (i32.add (i32.const 0x55000) (i32.shl (local.get $k) (i32.const 3)))))

            (local.set $c0 (i32.load (i32.add (i32.const 0x29000) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $c1 (i32.load (i32.add (i32.const 0x29004) (i32.shl (local.get $k) (i32.const 2)))))

            (local.set $v_x
              (f64x2.replace_lane 1
                (f64x2.splat (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c0) (i32.const 3)))))
                (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c1) (i32.const 3))))))

            (local.set $v_acc (f64x2.add (local.get $v_acc) (f64x2.mul (local.get $v_val) (local.get $v_x))))
            (local.set $k (i32.add (local.get $k) (i32.const 2)))
            (br $loop_vec)
          )
        )

        ;; Horizontal lane reduction
        (local.set $dot
          (f64.add
            (f64x2.extract_lane 0 (local.get $v_acc))
            (f64x2.extract_lane 1 (local.get $v_acc))))

        ;; Odd tail element if row length is odd
        (if (i32.lt_u (local.get $k) (local.get $end))
          (then
            (local.set $c0 (i32.load (i32.add (i32.const 0x29000) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $dot
              (f64.add
                (local.get $dot)
                (f64.mul
                  (f64.load (i32.add (i32.const 0x55000) (i32.shl (local.get $k) (i32.const 3))))
                  (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c0) (i32.const 3)))))))))

        (local.set $y_addr (i32.add (i32.const 0x19000) (i32.shl (local.get $row) (i32.const 3))))
        (local.set $y_new
          (f64.add
            (local.get $dot)
            (f64.mul (local.get $beta) (f64.load (local.get $y_addr)))))
        (f64.store (local.get $y_addr) (local.get $y_new))

        (local.set $norm_sq (f64.add (local.get $norm_sq) (f64.mul (local.get $y_new) (local.get $y_new))))
        (local.set $sum_y   (f64.add (local.get $sum_y) (local.get $y_new)))

        (local.set $bi (i32.add (local.get $bi) (i32.const 1)))
        (br $loop_rows)
      )
    )

    (local.get $norm_sq)
    (local.get $sum_y)
  )

  ;; Specialized 4-wide dual-accumulator SIMD128 kernel for Long-Row Hub Bucket (len >= 11)
  ;; Multi-value return: (sum_y_sq, sum_y)
  (func $spmv_long_bucket_simd (param $bucket_base i32) (param $bucket_len i32) (param $beta f64) (result f64 f64)
    (local $bi i32)
    (local $row i32)
    (local $k i32)
    (local $end i32)
    (local $c0 i32)
    (local $c1 i32)
    (local $c2 i32)
    (local $c3 i32)
    (local $acc0 v128)
    (local $acc1 v128)
    (local $v0 v128)
    (local $v1 v128)
    (local $x0 v128)
    (local $x1 v128)
    (local $dot f64)
    (local $y_addr i32)
    (local $y_new f64)
    (local $norm_sq f64)
    (local $sum_y f64)

    (local.set $norm_sq (f64.const 0.0))
    (local.set $sum_y (f64.const 0.0))
    (local.set $bi (i32.const 0))

    (block $done_rows
      (loop $loop_rows
        (br_if $done_rows (i32.ge_u (local.get $bi) (local.get $bucket_len)))

        (local.set $row
          (i32.load (i32.add (local.get $bucket_base) (i32.shl (local.get $bi) (i32.const 2)))))
        (local.set $k   (i32.load (i32.shl (local.get $row) (i32.const 2))))
        (local.set $end (i32.load (i32.shl (i32.add (local.get $row) (i32.const 1)) (i32.const 2))))

        (local.set $acc0 (v128.const f64x2 0.0 0.0))
        (local.set $acc1 (v128.const f64x2 0.0 0.0))

        ;; 4-wide unrolled dual-v128 dot product for long constraint rows
        (block $done_vec4
          (loop $loop_vec4
            (br_if $done_vec4 (i32.gt_u (i32.add (local.get $k) (i32.const 4)) (local.get $end)))

            (local.set $v0 (v128.load (i32.add (i32.const 0x55000) (i32.shl (local.get $k) (i32.const 3)))))
            (local.set $v1 (v128.load (i32.add (i32.const 0x55010) (i32.shl (local.get $k) (i32.const 3)))))

            (local.set $c0 (i32.load (i32.add (i32.const 0x29000) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $c1 (i32.load (i32.add (i32.const 0x29004) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $c2 (i32.load (i32.add (i32.const 0x29008) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $c3 (i32.load (i32.add (i32.const 0x2900C) (i32.shl (local.get $k) (i32.const 2)))))

            (local.set $x0
              (f64x2.replace_lane 1
                (f64x2.splat (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c0) (i32.const 3)))))
                (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c1) (i32.const 3))))))
            (local.set $x1
              (f64x2.replace_lane 1
                (f64x2.splat (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c2) (i32.const 3)))))
                (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c3) (i32.const 3))))))

            (local.set $acc0 (f64x2.add (local.get $acc0) (f64x2.mul (local.get $v0) (local.get $x0))))
            (local.set $acc1 (f64x2.add (local.get $acc1) (f64x2.mul (local.get $v1) (local.get $x1))))

            (local.set $k (i32.add (local.get $k) (i32.const 4)))
            (br $loop_vec4)
          )
        )

        (local.set $acc0 (f64x2.add (local.get $acc0) (local.get $acc1)))
        (local.set $dot
          (f64.add
            (f64x2.extract_lane 0 (local.get $acc0))
            (f64x2.extract_lane 1 (local.get $acc0))))

        ;; Scalar cleanup for remaining 0..3 elements
        (block $done_tail
          (loop $loop_tail
            (br_if $done_tail (i32.ge_u (local.get $k) (local.get $end)))
            (local.set $c0 (i32.load (i32.add (i32.const 0x29000) (i32.shl (local.get $k) (i32.const 2)))))
            (local.set $dot
              (f64.add
                (local.get $dot)
                (f64.mul
                  (f64.load (i32.add (i32.const 0x55000) (i32.shl (local.get $k) (i32.const 3))))
                  (f64.load (i32.add (i32.const 0x11000) (i32.shl (local.get $c0) (i32.const 3)))))))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $loop_tail)
          )
        )

        (local.set $y_addr (i32.add (i32.const 0x19000) (i32.shl (local.get $row) (i32.const 3))))
        (local.set $y_new
          (f64.add
            (local.get $dot)
            (f64.mul (local.get $beta) (f64.load (local.get $y_addr)))))
        (f64.store (local.get $y_addr) (local.get $y_new))

        (local.set $norm_sq (f64.add (local.get $norm_sq) (f64.mul (local.get $y_new) (local.get $y_new))))
        (local.set $sum_y   (f64.add (local.get $sum_y) (local.get $y_new)))

        (local.set $bi (i32.add (local.get $bi) (i32.const 1)))
        (br $loop_rows)
      )
    )

    (local.get $norm_sq)
    (local.get $sum_y)
  )

  ;; SIMD128 (f64x2) Krylov vector normalization: x[i] = y[i] * inv_norm, y[i] = y[i] * 0.5
  (func $normalize_step_simd (param $inv_norm f64)
    (local $off i32)
    (local $v_inv v128)
    (local $v_half v128)
    (local $vy v128)

    (local.set $v_inv (f64x2.splat (local.get $inv_norm)))
    (local.set $v_half (v128.const f64x2 0.5 0.5))
    (local.set $off (i32.const 0))

    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $off) (i32.const 32768)))
        (local.set $vy (v128.load (i32.add (i32.const 0x19000) (local.get $off))))
        (v128.store (i32.add (i32.const 0x11000) (local.get $off)) (f64x2.mul (local.get $vy) (local.get $v_inv)))
        (v128.store (i32.add (i32.const 0x19000) (local.get $off)) (f64x2.mul (local.get $vy) (local.get $v_half)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $loop)
      )
    )
  )

  ;; FNV-1a 64-bit hash over quantized dense f64 vector
  (func $hash_f64_vec (param $base i32) (param $len i32) (param $seed i64) (result i64)
    (local $i i32)
    (local $h i64)
    (local $v f64)
    (local $q i64)

    (local.set $h (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $v (f64.load (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3)))))
        ;; Quantize to 1e-6 fixed-point integer so hash is insensitive to sub-ULP rounding noise
        (local.set $q (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $v) (f64.const 1000000.0)))))
        (local.set $h (i64.xor (local.get $h) (local.get $q)))
        (local.set $h (i64.mul (local.get $h) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $h)
  )

  (func (export "benchmark") (result i64)
    (local $nnz i32)
    (local $n_short i32)
    (local $n_med i32)
    (local $n_long i32)
    (local $iter i32)
    (local $beta f64)
    (local $ns0 f64)
    (local $sy0 f64)
    (local $ns1 f64)
    (local $sy1 f64)
    (local $ns2 f64)
    (local $sy2 f64)
    (local $total_norm_sq f64)
    (local $total_sum f64)
    (local $inv_norm f64)
    (local $h i64)

    ;; 1. Construct procedural FEM CSR matrix & row-length buckets (multi-value return)
    (call $build_fem_csr)
    (local.set $n_long)
    (local.set $n_med)
    (local.set $n_short)
    (local.set $nnz)

    ;; 2. Initialize dense x and y vectors (with bulk memory.copy)
    (call $init_vectors)

    ;; Initialize FNV-1a-64 hash with CSR topology telemetry
    (local.set $h (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $nnz))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $n_short))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $n_med))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $n_long))) (i64.const 1099511628211)))

    ;; 3. Execute 28 iterative bucketed SpMV rounds: y = A*x + beta_t * y
    (local.set $iter (i32.const 0))
    (block $done_iter
      (loop $loop_iter
        (br_if $done_iter (i32.ge_u (local.get $iter) (i32.const 28)))

        ;; Cycle beta across {0.0, 0.25, -0.125, 0.375}
        (local.set $beta
          (f64.sub
            (f64.mul
              (f64.convert_i32_u (i32.and (local.get $iter) (i32.const 3)))
              (f64.const 0.1875))
            (f64.const 0.125)))

        ;; Dispatch all 3 length-bucketed SIMD128 SpMV kernels
        (call $spmv_bucket_simd (i32.const 0x05000) (local.get $n_short) (local.get $beta))
        (local.set $sy0)
        (local.set $ns0)

        (call $spmv_bucket_simd (i32.const 0x09000) (local.get $n_med) (local.get $beta))
        (local.set $sy1)
        (local.set $ns1)

        (call $spmv_long_bucket_simd (i32.const 0x0D000) (local.get $n_long) (local.get $beta))
        (local.set $sy2)
        (local.set $ns2)

        (local.set $total_norm_sq (f64.add (f64.add (local.get $ns0) (local.get $ns1)) (local.get $ns2)))
        (local.set $total_sum     (f64.add (f64.add (local.get $sy0) (local.get $sy1)) (local.get $sy2)))

        ;; Mix iteration norm & sum into checksum
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.trunc_f64_s (f64.nearest (f64.mul (f64.sqrt (local.get $total_norm_sq)) (f64.const 10000.0)))))
            (i64.const 1099511628211)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.trunc_f64_s (f64.nearest (f64.mul (local.get $total_sum) (f64.const 10000.0)))))
            (i64.const 1099511628211)))

        ;; Normalize x = y / ||y||_2 using SIMD128 for next Krylov SpMV round
        (local.set $inv_norm (f64.div (f64.const 1.0) (f64.sqrt (local.get $total_norm_sq))))
        (call $normalize_step_simd (local.get $inv_norm))

        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (br $loop_iter)
      )
    )

    ;; 4. Hash final normalized x and y vectors
    (local.set $h (call $hash_f64_vec (i32.const 0x11000) (i32.const 4096) (local.get $h)))
    (local.set $h (call $hash_f64_vec (i32.const 0x19000) (i32.const 4096) (local.get $h)))
    (local.get $h)
  )
)

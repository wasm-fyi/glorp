;; Least-Squares Conformal Maps (LSCM, Levy et al. 2002) Sparse UV Unwrapping Engine
;; WebAssembly 3.0 (WasmGC structs/arrays + Typed Function References + Relaxed SIMD)
;; Pure core ABI (zero imports), 100% deterministic and idempotent.

(module
  ;; ============================================================================
  ;; WasmGC Type Definitions & Typed Function References
  ;; ============================================================================
  (rec
    (type $f64arr (array (mut f64)))
    (type $i32arr (array (mut i32)))

    (type $Mesh (struct
      (field $nv i32)
      (field $nt i32)
      (field $px (ref $f64arr))
      (field $py (ref $f64arr))
      (field $pz (ref $f64arr))
      (field $t0 (ref $i32arr))
      (field $t1 (ref $i32arr))
      (field $t2 (ref $i32arr))
      (field $pin0 i32)
      (field $pin1 i32)
      (field $pin0u f64)
      (field $pin0v f64)
      (field $pin1u f64)
      (field $pin1v f64)
    ))

    (type $CSR (struct
      (field $n i32)
      (field $nnz i32)
      (field $rowptr (ref $i32arr))
      (field $colidx (ref $i32arr))
      (field $vals (ref $f64arr))
      (field $inv_diag (ref $f64arr))
    ))

    (type $System (struct
      (field $csr (ref $CSR))
      (field $rhs (ref $f64arr))
      (field $dof_map (ref $i32arr))
    ))

    (type $CGWork (struct
      (field $x (ref $f64arr))
      (field $r (ref $f64arr))
      (field $z (ref $f64arr))
      (field $p (ref $f64arr))
      (field $Ap (ref $f64arr))
    ))

    (type $PatchResult (struct
      (field $energy f64)
      (field $mean_cos_err f64)
      (field $residual f64)
      (field $iters i32)
      (field $hash i64)
    ))

    ;; Typed function references invoked via call_ref
    (type $SurfaceFn (func (param f64 f64) (result f64 f64 f64)))
    (type $MatVecFn (func (param (ref $CSR) (ref $f64arr) (ref $f64arr))))
    (type $PrecondFn (func (param (ref $CSR) (ref $f64arr) (ref $f64arr))))
  )

  ;; Declarative element segment for ref.func typed function references
  (elem declare func
    $surf_dome
    $surf_saddle
    $surf_shell
    $csr_matvec_relaxed
    $jacobi_precond_relaxed
  )

  ;; ============================================================================
  ;; Deterministic Math & SplitMix64 Hashing Utilities
  ;; ============================================================================

  ;; Pure polynomial sin(x) with range reduction to [-pi/2, pi/2]
  (func $fast_sin (param $x f64) (result f64)
    (local $k f64)
    (local $r f64)
    (local $r2 f64)
    (local $q f64)
    ;; k = nearest(x / (2*pi))
    (local.set $k
      (f64.nearest
        (f64.mul (local.get $x) (f64.const 0.15915494309189533577))))
    (local.set $r
      (f64.sub (local.get $x) (f64.mul (local.get $k) (f64.const 6.2831853071795864769))))
    ;; Reflect into [-pi/2, pi/2]
    (if (f64.gt (local.get $r) (f64.const 1.5707963267948966192))
      (then
        (local.set $r (f64.sub (f64.const 3.1415926535897932385) (local.get $r))))
      (else
        (if (f64.lt (local.get $r) (f64.const -1.5707963267948966192))
          (then
            (local.set $r (f64.sub (f64.const -3.1415926535897932385) (local.get $r)))))))
    (local.set $r2 (f64.mul (local.get $r) (local.get $r)))
    ;; Horner polynomial: 1 - r^2/6 + r^4/120 - r^6/5040 + r^8/362880 - r^10/39916800
    (local.set $q (f64.const -2.5052108385441718775e-8))
    (local.set $q (f64.add (f64.mul (local.get $q) (local.get $r2)) (f64.const 2.7557319223985890653e-6)))
    (local.set $q (f64.add (f64.mul (local.get $q) (local.get $r2)) (f64.const -1.9841269841269841270e-4)))
    (local.set $q (f64.add (f64.mul (local.get $q) (local.get $r2)) (f64.const 8.3333333333333333333e-3)))
    (local.set $q (f64.add (f64.mul (local.get $q) (local.get $r2)) (f64.const -1.6666666666666666667e-1)))
    (local.set $q (f64.add (f64.mul (local.get $q) (local.get $r2)) (f64.const 1.0)))
    (f64.mul (local.get $r) (local.get $q))
  )

  (func $fast_cos (param $x f64) (result f64)
    (call $fast_sin (f64.add (local.get $x) (f64.const 1.5707963267948966192)))
  )

  ;; Pure polynomial exp(x) for moderate x via 1/16 range scaling + 4 squarings
  (func $fast_exp (param $x f64) (result f64)
    (local $t f64)
    (local $s f64)
    (if (f64.lt (local.get $x) (f64.const -32.0))
      (then (return (f64.const 0.0))))
    (local.set $t (f64.mul (local.get $x) (f64.const 0.0625)))
    (local.set $s (f64.const 1.3888888888888888889e-3)) ;; 1/720
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 8.3333333333333333333e-3))) ;; 1/120
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 4.1666666666666666667e-2))) ;; 1/24
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 1.6666666666666666667e-1))) ;; 1/6
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 0.5)))
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 1.0)))
    (local.set $s (f64.add (f64.mul (local.get $s) (local.get $t)) (f64.const 1.0)))
    (local.set $s (f64.mul (local.get $s) (local.get $s)))
    (local.set $s (f64.mul (local.get $s) (local.get $s)))
    (local.set $s (f64.mul (local.get $s) (local.get $s)))
    (f64.mul (local.get $s) (local.get $s))
  )

  ;; SplitMix64 mixing step
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local $z i64)
    (local.set $z
      (i64.add
        (i64.xor (local.get $h) (local.get $v))
        (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; Quantize f64 to i64 at 1e6 scale for deterministic hashing
  (func $quantize_f64 (param $v f64) (result i64)
    (i64.trunc_sat_f64_s (f64.nearest (f64.mul (local.get $v) (f64.const 1000000.0))))
  )

  ;; ============================================================================
  ;; Procedural Curved 3D Surface Patch Evaluators (Typed Function References)
  ;; ============================================================================

  ;; Patch 0: Hemispherical dome with radial ripples (positive Gaussian curvature)
  (func $surf_dome (type $SurfaceFn) (param $u f64) (param $v f64) (result f64 f64 f64)
    (local $r2 f64)
    (local $r f64)
    (local $z f64)
    (local.set $r2 (f64.add (f64.mul (local.get $u) (local.get $u)) (f64.mul (local.get $v) (local.get $v))))
    (local.set $r (f64.sqrt (local.get $r2)))
    (local.set $z
      (f64.add
        (f64.mul (f64.const 0.95) (call $fast_cos (f64.mul (local.get $r) (f64.const 0.92))))
        (f64.mul
          (f64.const 0.09)
          (f64.mul
            (call $fast_sin (f64.mul (local.get $u) (f64.const 3.5)))
            (call $fast_cos (f64.mul (local.get $v) (f64.const 3.5)))))))
    (f64.mul (local.get $u) (f64.const 1.1))
    (f64.mul (local.get $v) (f64.const 1.1))
    (local.get $z)
  )

  ;; Patch 1: Hyperbolic paraboloid saddle with twist (negative Gaussian curvature)
  (func $surf_saddle (type $SurfaceFn) (param $u f64) (param $v f64) (result f64 f64 f64)
    (local $x f64)
    (local $y f64)
    (local $z f64)
    (local.set $x (f64.add (local.get $u) (f64.mul (f64.const 0.08) (f64.mul (local.get $u) (f64.mul (local.get $v) (local.get $v))))))
    (local.set $y (f64.sub (local.get $v) (f64.mul (f64.const 0.07) (f64.mul (local.get $v) (f64.mul (local.get $u) (local.get $u))))))
    (local.set $z
      (f64.add
        (f64.mul (f64.const 0.58) (f64.sub (f64.mul (local.get $u) (local.get $u)) (f64.mul (local.get $v) (local.get $v))))
        (f64.mul
          (f64.const 0.14)
          (f64.mul
            (call $fast_sin (f64.mul (local.get $u) (f64.const 2.6)))
            (call $fast_sin (f64.mul (local.get $v) (f64.const 2.6)))))))
    (local.get $x)
    (local.get $y)
    (local.get $z)
  )

  ;; Patch 2: Multi-peak organic curved shell (mixed curvature)
  (func $surf_shell (type $SurfaceFn) (param $u f64) (param $v f64) (result f64 f64 f64)
    (local $d1 f64)
    (local $d2 f64)
    (local $du1 f64)
    (local $dv1 f64)
    (local $du2 f64)
    (local $dv2 f64)
    (local $z f64)
    (local.set $du1 (f64.sub (local.get $u) (f64.const 0.38)))
    (local.set $dv1 (f64.sub (local.get $v) (f64.const 0.30)))
    (local.set $d1 (f64.add (f64.mul (local.get $du1) (local.get $du1)) (f64.mul (local.get $dv1) (local.get $dv1))))

    (local.set $du2 (f64.add (local.get $u) (f64.const 0.42)))
    (local.set $dv2 (f64.add (local.get $v) (f64.const 0.32)))
    (local.set $d2 (f64.add (f64.mul (local.get $du2) (local.get $du2)) (f64.mul (local.get $dv2) (local.get $dv2))))

    (local.set $z
      (f64.add
        (f64.add
          (f64.mul (f64.const 0.78) (call $fast_exp (f64.mul (f64.const -3.4) (local.get $d1))))
          (f64.mul (f64.const -0.56) (call $fast_exp (f64.mul (f64.const -3.0) (local.get $d2)))))
        (f64.mul (f64.const 0.08) (call $fast_cos (f64.sub (f64.mul (local.get $u) (f64.const 3.2)) (f64.mul (local.get $v) (f64.const 2.4)))))))
    (f64.mul (local.get $u) (f64.const 1.05))
    (f64.mul (local.get $v) (f64.const 1.05))
    (local.get $z)
  )

  ;; ============================================================================
  ;; Mesh Generation in WasmGC Structs & Arrays
  ;; ============================================================================

  (func $build_patch_mesh
    (param $grid_n i32)
    (param $surf (ref $SurfaceFn))
    (result (ref $Mesh))

    (local $nv i32)
    (local $nt i32)
    (local $px (ref $f64arr))
    (local $py (ref $f64arr))
    (local $pz (ref $f64arr))
    (local $t0 (ref $i32arr))
    (local $t1 (ref $i32arr))
    (local $t2 (ref $i32arr))
    (local $iy i32)
    (local $ix i32)
    (local $vid i32)
    (local $ti i32)
    (local $inv_nm1 f64)
    (local $u f64)
    (local $v f64)
    (local $x f64)
    (local $y f64)
    (local $z f64)
    (local $v00 i32)
    (local $v10 i32)
    (local $v01 i32)
    (local $v11 i32)

    (local.set $nv (i32.mul (local.get $grid_n) (local.get $grid_n)))
    (local.set $nt
      (i32.mul
        (i32.const 2)
        (i32.mul
          (i32.sub (local.get $grid_n) (i32.const 1))
          (i32.sub (local.get $grid_n) (i32.const 1)))))

    (local.set $px (array.new_default $f64arr (local.get $nv)))
    (local.set $py (array.new_default $f64arr (local.get $nv)))
    (local.set $pz (array.new_default $f64arr (local.get $nv)))
    (local.set $t0 (array.new_default $i32arr (local.get $nt)))
    (local.set $t1 (array.new_default $i32arr (local.get $nt)))
    (local.set $t2 (array.new_default $i32arr (local.get $nt)))

    (local.set $inv_nm1
      (f64.div (f64.const 2.0) (f64.convert_i32_s (i32.sub (local.get $grid_n) (i32.const 1)))))

    ;; Evaluate 3D surface positions via typed function reference call_ref $SurfaceFn
    (local.set $iy (i32.const 0))
    (loop $row_loop
      (if (i32.lt_s (local.get $iy) (local.get $grid_n))
        (then
          (local.set $v (f64.add (f64.const -1.0) (f64.mul (f64.convert_i32_s (local.get $iy)) (local.get $inv_nm1))))
          (local.set $ix (i32.const 0))
          (loop $col_loop
            (if (i32.lt_s (local.get $ix) (local.get $grid_n))
              (then
                (local.set $u (f64.add (f64.const -1.0) (f64.mul (f64.convert_i32_s (local.get $ix)) (local.get $inv_nm1))))
                (local.set $vid (i32.add (i32.mul (local.get $iy) (local.get $grid_n)) (local.get $ix)))
                ;; Multi-value call_ref returning (x, y, z)
                (call_ref $SurfaceFn (local.get $u) (local.get $v) (local.get $surf))
                (local.set $z)
                (local.set $y)
                (local.set $x)
                (array.set $f64arr (local.get $px) (local.get $vid) (local.get $x))
                (array.set $f64arr (local.get $py) (local.get $vid) (local.get $y))
                (array.set $f64arr (local.get $pz) (local.get $vid) (local.get $z))
                (local.set $ix (i32.add (local.get $ix) (i32.const 1)))
                (br $col_loop))))
          (local.set $iy (i32.add (local.get $iy) (i32.const 1)))
          (br $row_loop))))

    ;; Alternating diagonal triangulation
    (local.set $ti (i32.const 0))
    (local.set $iy (i32.const 0))
    (loop $ty_loop
      (if (i32.lt_s (local.get $iy) (i32.sub (local.get $grid_n) (i32.const 1)))
        (then
          (local.set $ix (i32.const 0))
          (loop $tx_loop
            (if (i32.lt_s (local.get $ix) (i32.sub (local.get $grid_n) (i32.const 1)))
              (then
                (local.set $v00 (i32.add (i32.mul (local.get $iy) (local.get $grid_n)) (local.get $ix)))
                (local.set $v10 (i32.add (local.get $v00) (i32.const 1)))
                (local.set $v01 (i32.add (local.get $v00) (local.get $grid_n)))
                (local.set $v11 (i32.add (local.get $v01) (i32.const 1)))
                (if (i32.eqz (i32.and (i32.add (local.get $ix) (local.get $iy)) (i32.const 1)))
                  (then
                    (array.set $i32arr (local.get $t0) (local.get $ti) (local.get $v00))
                    (array.set $i32arr (local.get $t1) (local.get $ti) (local.get $v10))
                    (array.set $i32arr (local.get $t2) (local.get $ti) (local.get $v11))
                    (local.set $ti (i32.add (local.get $ti) (i32.const 1)))
                    (array.set $i32arr (local.get $t0) (local.get $ti) (local.get $v00))
                    (array.set $i32arr (local.get $t1) (local.get $ti) (local.get $v11))
                    (array.set $i32arr (local.get $t2) (local.get $ti) (local.get $v01))
                    (local.set $ti (i32.add (local.get $ti) (i32.const 1))))
                  (else
                    (array.set $i32arr (local.get $t0) (local.get $ti) (local.get $v00))
                    (array.set $i32arr (local.get $t1) (local.get $ti) (local.get $v10))
                    (array.set $i32arr (local.get $t2) (local.get $ti) (local.get $v01))
                    (local.set $ti (i32.add (local.get $ti) (i32.const 1)))
                    (array.set $i32arr (local.get $t0) (local.get $ti) (local.get $v10))
                    (array.set $i32arr (local.get $t1) (local.get $ti) (local.get $v11))
                    (array.set $i32arr (local.get $t2) (local.get $ti) (local.get $v01))
                    (local.set $ti (i32.add (local.get $ti) (i32.const 1)))))
                (local.set $ix (i32.add (local.get $ix) (i32.const 1)))
                (br $tx_loop))))
          (local.set $iy (i32.add (local.get $iy) (i32.const 1)))
          (br $ty_loop))))

    ;; Pin two maximally distant opposite corner vertices to UV anchors (0, 0) and (1, 1)
    (struct.new $Mesh
      (local.get $nv)
      (local.get $nt)
      (local.get $px)
      (local.get $py)
      (local.get $pz)
      (local.get $t0)
      (local.get $t1)
      (local.get $t2)
      (i32.const 0)
      (i32.sub (local.get $nv) (i32.const 1))
      (f64.const 0.0)
      (f64.const 0.0)
      (f64.const 1.0)
      (f64.const 1.0)
    )
  )

  ;; ============================================================================
  ;; Sparse Normal Equations Assembly (A = M^T M, b = -M_free^T M_pin x_pin)
  ;; ============================================================================

  ;; Insert/accumulate (row, col, val) into fixed-stride WasmGC row accumulator (stride = 32)
  (func $row_accum
    (param $col_buf (ref $i32arr))
    (param $val_buf (ref $f64arr))
    (param $row_len (ref $i32arr))
    (param $row i32)
    (param $col i32)
    (param $val f64)

    (local $base i32)
    (local $len i32)
    (local $k i32)
    (local $pos i32)

    (if (f64.eq (local.get $val) (f64.const 0.0))
      (then (return)))

    (local.set $base (i32.shl (local.get $row) (i32.const 5))) ;; row * 32
    (local.set $len (array.get $i32arr (local.get $row_len) (local.get $row)))
    (local.set $k (i32.const 0))

    (loop $scan
      (if (i32.lt_s (local.get $k) (local.get $len))
        (then
          (local.set $pos (i32.add (local.get $base) (local.get $k)))
          (if (i32.eq (array.get $i32arr (local.get $col_buf) (local.get $pos)) (local.get $col))
            (then
              (array.set $f64arr (local.get $val_buf) (local.get $pos)
                (f64.add (array.get $f64arr (local.get $val_buf) (local.get $pos)) (local.get $val)))
              (return)))
          (local.set $k (i32.add (local.get $k) (i32.const 1)))
          (br $scan))))

    ;; Append new entry
    (local.set $pos (i32.add (local.get $base) (local.get $len)))
    (array.set $i32arr (local.get $col_buf) (local.get $pos) (local.get $col))
    (array.set $f64arr (local.get $val_buf) (local.get $pos) (local.get $val))
    (array.set $i32arr (local.get $row_len) (local.get $row) (i32.add (local.get $len) (i32.const 1)))
  )

  ;; Assemble the exact 2*(nv-2) x 2*(nv-2) SPD LSCM normal equations into WasmGC $CSR + RHS
  (func $assemble_lscm_system (param $m (ref $Mesh)) (result (ref $System))
    (local $nv i32)
    (local $nt i32)
    (local $pin0 i32)
    (local $pin1 i32)
    (local $nf i32)
    (local $ndof i32)
    (local $dof_map (ref $i32arr))
    (local $col_buf (ref $i32arr))
    (local $val_buf (ref $f64arr))
    (local $row_len (ref $i32arr))
    (local $rhs (ref $f64arr))
    (local $v i32)
    (local $fi i32)
    (local $t i32)

    ;; Triangle geometry locals
    (local $v0 i32) (local $v1 i32) (local $v2 i32)
    (local $p0x f64) (local $p0y f64) (local $p0z f64)
    (local $e1x f64) (local $e1y f64) (local $e1z f64)
    (local $e2x f64) (local $e2y f64) (local $e2z f64)
    (local $len1 f64) (local $inv_len1 f64)
    (local $xx f64) (local $xy f64) (local $xz f64)
    (local $nx f64) (local $ny f64) (local $nz f64)
    (local $dbl_area f64) (local $inv_da f64)
    (local $yx f64) (local $yy f64) (local $yz f64)
    (local $x1 f64) (local $x2 f64) (local $y2 f64)
    (local $scale f64)

    ;; Per-triangle conformal weights in 3-element WasmGC arrays
    (local $tri_v (ref $i32arr))
    (local $wa (ref $f64arr))
    (local $wb (ref $f64arr))
    (local $ii i32) (local $jj i32)
    (local $vi i32) (local $vj i32)
    (local $di i32) (local $dj i32)
    (local $ai f64) (local $bi f64) (local $aj f64) (local $bj f64)
    (local $cij f64) (local $dij f64)
    (local $ru i32) (local $rv i32) (local $cu i32) (local $cv i32)
    (local $pu f64) (local $pv f64)

    ;; CSR compaction locals
    (local $rowptr (ref $i32arr))
    (local $colidx (ref $i32arr))
    (local $vals (ref $f64arr))
    (local $inv_diag (ref $f64arr))
    (local $nnz i32)
    (local $r i32)
    (local $len i32)
    (local $base i32)
    (local $k i32)
    (local $j i32)
    (local $key_c i32)
    (local $key_v f64)
    (local $out_p i32)
    (local $diag_v f64)

    (local.set $nv (struct.get $Mesh $nv (local.get $m)))
    (local.set $nt (struct.get $Mesh $nt (local.get $m)))
    (local.set $pin0 (struct.get $Mesh $pin0 (local.get $m)))
    (local.set $pin1 (struct.get $Mesh $pin1 (local.get $m)))
    (local.set $nf (i32.sub (local.get $nv) (i32.const 2)))
    (local.set $ndof (i32.shl (local.get $nf) (i32.const 1)))

    ;; Build vertex -> free index map (-1 for pinned anchors)
    (local.set $dof_map (array.new_default $i32arr (local.get $nv)))
    (local.set $fi (i32.const 0))
    (local.set $v (i32.const 0))
    (loop $map_loop
      (if (i32.lt_s (local.get $v) (local.get $nv))
        (then
          (if (i32.or (i32.eq (local.get $v) (local.get $pin0)) (i32.eq (local.get $v) (local.get $pin1)))
            (then
              (array.set $i32arr (local.get $dof_map) (local.get $v) (i32.const -1)))
            (else
              (array.set $i32arr (local.get $dof_map) (local.get $v) (local.get $fi))
              (local.set $fi (i32.add (local.get $fi) (i32.const 1)))))
          (local.set $v (i32.add (local.get $v) (i32.const 1)))
          (br $map_loop))))

    (local.set $col_buf (array.new_default $i32arr (i32.shl (local.get $ndof) (i32.const 5))))
    (local.set $val_buf (array.new_default $f64arr (i32.shl (local.get $ndof) (i32.const 5))))
    (local.set $row_len (array.new_default $i32arr (local.get $ndof)))
    (local.set $rhs (array.new_default $f64arr (local.get $ndof)))
    (local.set $tri_v (array.new_default $i32arr (i32.const 3)))
    (local.set $wa (array.new_default $f64arr (i32.const 3)))
    (local.set $wb (array.new_default $f64arr (i32.const 3)))

    ;; Loop over every triangle and accumulate LSCM normal equations
    (local.set $t (i32.const 0))
    (loop $tri_loop
      (if (i32.lt_s (local.get $t) (local.get $nt))
        (then
          (local.set $v0 (array.get $i32arr (struct.get $Mesh $t0 (local.get $m)) (local.get $t)))
          (local.set $v1 (array.get $i32arr (struct.get $Mesh $t1 (local.get $m)) (local.get $t)))
          (local.set $v2 (array.get $i32arr (struct.get $Mesh $t2 (local.get $m)) (local.get $t)))

          (local.set $p0x (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v0)))
          (local.set $p0y (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v0)))
          (local.set $p0z (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v0)))

          (local.set $e1x (f64.sub (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v1)) (local.get $p0x)))
          (local.set $e1y (f64.sub (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v1)) (local.get $p0y)))
          (local.set $e1z (f64.sub (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v1)) (local.get $p0z)))

          (local.set $e2x (f64.sub (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v2)) (local.get $p0x)))
          (local.set $e2y (f64.sub (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v2)) (local.get $p0y)))
          (local.set $e2z (f64.sub (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v2)) (local.get $p0z)))

          ;; Local orthonormal frame: x_hat = e1 / |e1|, n_hat = (e1 x e2) / |e1 x e2|, y_hat = n_hat x x_hat
          (local.set $len1
            (f64.sqrt
              (f64.add
                (f64.add (f64.mul (local.get $e1x) (local.get $e1x)) (f64.mul (local.get $e1y) (local.get $e1y)))
                (f64.mul (local.get $e1z) (local.get $e1z)))))
          (local.set $inv_len1 (f64.div (f64.const 1.0) (local.get $len1)))
          (local.set $xx (f64.mul (local.get $e1x) (local.get $inv_len1)))
          (local.set $xy (f64.mul (local.get $e1y) (local.get $inv_len1)))
          (local.set $xz (f64.mul (local.get $e1z) (local.get $inv_len1)))

          (local.set $nx (f64.sub (f64.mul (local.get $e1y) (local.get $e2z)) (f64.mul (local.get $e1z) (local.get $e2y))))
          (local.set $ny (f64.sub (f64.mul (local.get $e1z) (local.get $e2x)) (f64.mul (local.get $e1x) (local.get $e2z))))
          (local.set $nz (f64.sub (f64.mul (local.get $e1x) (local.get $e2y)) (f64.mul (local.get $e1y) (local.get $e2x))))
          (local.set $dbl_area
            (f64.sqrt
              (f64.add
                (f64.add (f64.mul (local.get $nx) (local.get $nx)) (f64.mul (local.get $ny) (local.get $ny)))
                (f64.mul (local.get $nz) (local.get $nz)))))
          (local.set $inv_da (f64.div (f64.const 1.0) (local.get $dbl_area)))
          (local.set $nx (f64.mul (local.get $nx) (local.get $inv_da)))
          (local.set $ny (f64.mul (local.get $ny) (local.get $inv_da)))
          (local.set $nz (f64.mul (local.get $nz) (local.get $inv_da)))

          (local.set $yx (f64.sub (f64.mul (local.get $ny) (local.get $xz)) (f64.mul (local.get $nz) (local.get $xy))))
          (local.set $yy (f64.sub (f64.mul (local.get $nz) (local.get $xx)) (f64.mul (local.get $nx) (local.get $xz))))
          (local.set $yz (f64.sub (f64.mul (local.get $nx) (local.get $xy)) (f64.mul (local.get $ny) (local.get $xx))))

          (local.set $x1 (local.get $len1))
          (local.set $x2
            (f64.add
              (f64.add (f64.mul (local.get $e2x) (local.get $xx)) (f64.mul (local.get $e2y) (local.get $xy)))
              (f64.mul (local.get $e2z) (local.get $xz))))
          (local.set $y2
            (f64.add
              (f64.add (f64.mul (local.get $e2x) (local.get $yx)) (f64.mul (local.get $e2y) (local.get $yy)))
              (f64.mul (local.get $e2z) (local.get $yz))))

          ;; Conformal weights scaled by 1 / sqrt(2 * Area)
          (local.set $scale (f64.div (f64.const 1.0) (f64.sqrt (local.get $dbl_area))))
          (array.set $i32arr (local.get $tri_v) (i32.const 0) (local.get $v0))
          (array.set $i32arr (local.get $tri_v) (i32.const 1) (local.get $v1))
          (array.set $i32arr (local.get $tri_v) (i32.const 2) (local.get $v2))

          (array.set $f64arr (local.get $wa) (i32.const 0) (f64.mul (f64.neg (local.get $y2)) (local.get $scale)))
          (array.set $f64arr (local.get $wb) (i32.const 0) (f64.mul (f64.sub (local.get $x2) (local.get $x1)) (local.get $scale)))

          (array.set $f64arr (local.get $wa) (i32.const 1) (f64.mul (local.get $y2) (local.get $scale)))
          (array.set $f64arr (local.get $wb) (i32.const 1) (f64.mul (f64.neg (local.get $x2)) (local.get $scale)))

          (array.set $f64arr (local.get $wa) (i32.const 2) (f64.const 0.0))
          (array.set $f64arr (local.get $wb) (i32.const 2) (f64.mul (local.get $x1) (local.get $scale)))

          ;; Assemble 3x3 vertex pairs into 2x2 UV normal-equation blocks
          (local.set $ii (i32.const 0))
          (loop $i_loop
            (if (i32.lt_s (local.get $ii) (i32.const 3))
              (then
                (local.set $vi (array.get $i32arr (local.get $tri_v) (local.get $ii)))
                (local.set $di (array.get $i32arr (local.get $dof_map) (local.get $vi)))
                (if (i32.ge_s (local.get $di) (i32.const 0))
                  (then
                    (local.set $ru (i32.shl (local.get $di) (i32.const 1)))
                    (local.set $rv (i32.add (local.get $ru) (i32.const 1)))
                    (local.set $ai (array.get $f64arr (local.get $wa) (local.get $ii)))
                    (local.set $bi (array.get $f64arr (local.get $wb) (local.get $ii)))

                    (local.set $jj (i32.const 0))
                    (loop $j_loop
                      (if (i32.lt_s (local.get $jj) (i32.const 3))
                        (then
                          (local.set $vj (array.get $i32arr (local.get $tri_v) (local.get $jj)))
                          (local.set $dj (array.get $i32arr (local.get $dof_map) (local.get $vj)))
                          (local.set $aj (array.get $f64arr (local.get $wa) (local.get $jj)))
                          (local.set $bj (array.get $f64arr (local.get $wb) (local.get $jj)))

                          (local.set $cij (f64.add (f64.mul (local.get $ai) (local.get $aj)) (f64.mul (local.get $bi) (local.get $bj))))
                          (local.set $dij (f64.sub (f64.mul (local.get $bi) (local.get $aj)) (f64.mul (local.get $ai) (local.get $bj))))

                          (if (i32.ge_s (local.get $dj) (i32.const 0))
                            (then
                              ;; Free-Free block
                              (local.set $cu (i32.shl (local.get $dj) (i32.const 1)))
                              (local.set $cv (i32.add (local.get $cu) (i32.const 1)))
                              (call $row_accum (local.get $col_buf) (local.get $val_buf) (local.get $row_len) (local.get $ru) (local.get $cu) (local.get $cij))
                              (call $row_accum (local.get $col_buf) (local.get $val_buf) (local.get $row_len) (local.get $ru) (local.get $cv) (local.get $dij))
                              (call $row_accum (local.get $col_buf) (local.get $val_buf) (local.get $row_len) (local.get $rv) (local.get $cu) (f64.neg (local.get $dij)))
                              (call $row_accum (local.get $col_buf) (local.get $val_buf) (local.get $row_len) (local.get $rv) (local.get $cv) (local.get $cij)))
                            (else
                              ;; Free-Pinned boundary anchor contribution moved to RHS
                              (if (i32.eq (local.get $vj) (local.get $pin0))
                                (then
                                  (local.set $pu (struct.get $Mesh $pin0u (local.get $m)))
                                  (local.set $pv (struct.get $Mesh $pin0v (local.get $m))))
                                (else
                                  (local.set $pu (struct.get $Mesh $pin1u (local.get $m)))
                                  (local.set $pv (struct.get $Mesh $pin1v (local.get $m)))))
                              (array.set $f64arr (local.get $rhs) (local.get $ru)
                                (f64.sub
                                  (array.get $f64arr (local.get $rhs) (local.get $ru))
                                  (f64.add (f64.mul (local.get $cij) (local.get $pu)) (f64.mul (local.get $dij) (local.get $pv)))))
                              (array.set $f64arr (local.get $rhs) (local.get $rv)
                                (f64.sub
                                  (array.get $f64arr (local.get $rhs) (local.get $rv))
                                  (f64.add (f64.mul (f64.neg (local.get $dij)) (local.get $pu)) (f64.mul (local.get $cij) (local.get $pv)))))))
                          (local.set $jj (i32.add (local.get $jj) (i32.const 1)))
                          (br $j_loop))))))
                (local.set $ii (i32.add (local.get $ii) (i32.const 1)))
                (br $i_loop))))

          (local.set $t (i32.add (local.get $t) (i32.const 1)))
          (br $tri_loop))))

    ;; Compact rows into sorted CSR + extract Jacobi inverse diagonal
    (local.set $rowptr (array.new_default $i32arr (i32.add (local.get $ndof) (i32.const 1))))
    (local.set $nnz (i32.const 0))
    (local.set $r (i32.const 0))
    (loop $cnt_loop
      (if (i32.lt_s (local.get $r) (local.get $ndof))
        (then
          (array.set $i32arr (local.get $rowptr) (local.get $r) (local.get $nnz))
          (local.set $nnz (i32.add (local.get $nnz) (array.get $i32arr (local.get $row_len) (local.get $r))))
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $cnt_loop))))
    (array.set $i32arr (local.get $rowptr) (local.get $ndof) (local.get $nnz))

    (local.set $colidx (array.new_default $i32arr (local.get $nnz)))
    (local.set $vals (array.new_default $f64arr (local.get $nnz)))
    (local.set $inv_diag (array.new_default $f64arr (local.get $ndof)))

    (local.set $r (i32.const 0))
    (loop $pack_loop
      (if (i32.lt_s (local.get $r) (local.get $ndof))
        (then
          (local.set $base (i32.shl (local.get $r) (i32.const 5)))
          (local.set $len (array.get $i32arr (local.get $row_len) (local.get $r)))

          ;; Insertion sort row entries by ascending column index
          (local.set $k (i32.const 1))
          (loop $sort_outer
            (if (i32.lt_s (local.get $k) (local.get $len))
              (then
                (local.set $key_c (array.get $i32arr (local.get $col_buf) (i32.add (local.get $base) (local.get $k))))
                (local.set $key_v (array.get $f64arr (local.get $val_buf) (i32.add (local.get $base) (local.get $k))))
                (local.set $j (local.get $k))
                (loop $sort_inner
                  (if (i32.gt_s (local.get $j) (i32.const 0))
                    (then
                      (if (i32.gt_s
                            (array.get $i32arr (local.get $col_buf) (i32.add (local.get $base) (i32.sub (local.get $j) (i32.const 1))))
                            (local.get $key_c))
                        (then
                          (array.set $i32arr (local.get $col_buf) (i32.add (local.get $base) (local.get $j))
                            (array.get $i32arr (local.get $col_buf) (i32.add (local.get $base) (i32.sub (local.get $j) (i32.const 1)))))
                          (array.set $f64arr (local.get $val_buf) (i32.add (local.get $base) (local.get $j))
                            (array.get $f64arr (local.get $val_buf) (i32.add (local.get $base) (i32.sub (local.get $j) (i32.const 1)))))
                          (local.set $j (i32.sub (local.get $j) (i32.const 1)))
                          (br $sort_inner))))))
                (array.set $i32arr (local.get $col_buf) (i32.add (local.get $base) (local.get $j)) (local.get $key_c))
                (array.set $f64arr (local.get $val_buf) (i32.add (local.get $base) (local.get $j)) (local.get $key_v))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $sort_outer))))

          ;; Copy into packed CSR and record 1 / diag
          (local.set $out_p (array.get $i32arr (local.get $rowptr) (local.get $r)))
          (local.set $diag_v (f64.const 1.0))
          (local.set $k (i32.const 0))
          (loop $copy_loop
            (if (i32.lt_s (local.get $k) (local.get $len))
              (then
                (local.set $key_c (array.get $i32arr (local.get $col_buf) (i32.add (local.get $base) (local.get $k))))
                (local.set $key_v (array.get $f64arr (local.get $val_buf) (i32.add (local.get $base) (local.get $k))))
                (array.set $i32arr (local.get $colidx) (i32.add (local.get $out_p) (local.get $k)) (local.get $key_c))
                (array.set $f64arr (local.get $vals) (i32.add (local.get $out_p) (local.get $k)) (local.get $key_v))
                (if (i32.eq (local.get $key_c) (local.get $r))
                  (then (local.set $diag_v (local.get $key_v))))
                (local.set $k (i32.add (local.get $k) (i32.const 1)))
                (br $copy_loop))))
          (array.set $f64arr (local.get $inv_diag) (local.get $r) (f64.div (f64.const 1.0) (local.get $diag_v)))

          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $pack_loop))))

    (struct.new $System
      (struct.new $CSR
        (local.get $ndof)
        (local.get $nnz)
        (local.get $rowptr)
        (local.get $colidx)
        (local.get $vals)
        (local.get $inv_diag))
      (local.get $rhs)
      (local.get $dof_map)
    )
  )

  ;; ============================================================================
  ;; Relaxed-SIMD Linear Algebra Kernels on WasmGC Arrays
  ;; ============================================================================

  ;; Vectorized dot product using f64x2.relaxed_madd (N is guaranteed even: N = 2*nf)
  (func $vec_dot_relaxed (param $a (ref $f64arr)) (param $b (ref $f64arr)) (param $n i32) (result f64)
    (local $i i32)
    (local $acc v128)
    (local $va v128)
    (local $vb v128)

    (local.set $acc (f64x2.splat (f64.const 0.0)))
    (local.set $i (i32.const 0))
    (loop $dot_loop
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (local.set $va
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $a) (local.get $i)))
              (array.get $f64arr (local.get $a) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vb
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $b) (local.get $i)))
              (array.get $f64arr (local.get $b) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $acc (f64x2.relaxed_madd (local.get $va) (local.get $vb) (local.get $acc)))
          (local.set $i (i32.add (local.get $i) (i32.const 2)))
          (br $dot_loop))))
    (f64.add (f64x2.extract_lane 0 (local.get $acc)) (f64x2.extract_lane 1 (local.get $acc)))
  )

  ;; Vectorized AXPY: y[i] += alpha * x[i] using f64x2.relaxed_madd
  (func $vec_axpy_relaxed (param $y (ref $f64arr)) (param $x (ref $f64arr)) (param $alpha f64) (param $n i32)
    (local $i i32)
    (local $va v128)
    (local $vx v128)
    (local $vy v128)
    (local $vr v128)

    (local.set $va (f64x2.splat (local.get $alpha)))
    (local.set $i (i32.const 0))
    (loop $axpy_loop
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (local.set $vx
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $x) (local.get $i)))
              (array.get $f64arr (local.get $x) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vy
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $y) (local.get $i)))
              (array.get $f64arr (local.get $y) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vr (f64x2.relaxed_madd (local.get $va) (local.get $vx) (local.get $vy)))
          (array.set $f64arr (local.get $y) (local.get $i) (f64x2.extract_lane 0 (local.get $vr)))
          (array.set $f64arr (local.get $y) (i32.add (local.get $i) (i32.const 1)) (f64x2.extract_lane 1 (local.get $vr)))
          (local.set $i (i32.add (local.get $i) (i32.const 2)))
          (br $axpy_loop))))
  )

  ;; Vectorized XPAY: p[i] = z[i] + beta * p[i] using f64x2.relaxed_madd
  (func $vec_xpay_relaxed (param $p (ref $f64arr)) (param $z (ref $f64arr)) (param $beta f64) (param $n i32)
    (local $i i32)
    (local $vb v128)
    (local $vp v128)
    (local $vz v128)
    (local $vr v128)

    (local.set $vb (f64x2.splat (local.get $beta)))
    (local.set $i (i32.const 0))
    (loop $xpay_loop
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (local.set $vp
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $p) (local.get $i)))
              (array.get $f64arr (local.get $p) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vz
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $z) (local.get $i)))
              (array.get $f64arr (local.get $z) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vr (f64x2.relaxed_madd (local.get $vb) (local.get $vp) (local.get $vz)))
          (array.set $f64arr (local.get $p) (local.get $i) (f64x2.extract_lane 0 (local.get $vr)))
          (array.set $f64arr (local.get $p) (i32.add (local.get $i) (i32.const 1)) (f64x2.extract_lane 1 (local.get $vr)))
          (local.set $i (i32.add (local.get $i) (i32.const 2)))
          (br $xpay_loop))))
  )

  ;; Typed function reference target: Sparse CSR SpMV y = A * x with 2-wide f64x2.relaxed_madd
  (func $csr_matvec_relaxed (type $MatVecFn)
    (param $csr (ref $CSR))
    (param $x (ref $f64arr))
    (param $y (ref $f64arr))

    (local $n i32)
    (local $rowptr (ref $i32arr))
    (local $colidx (ref $i32arr))
    (local $vals (ref $f64arr))
    (local $r i32)
    (local $k i32)
    (local $end i32)
    (local $end2 i32)
    (local $acc v128)
    (local $va v128)
    (local $vx v128)
    (local $sum f64)

    (local.set $n (struct.get $CSR $n (local.get $csr)))
    (local.set $rowptr (struct.get $CSR $rowptr (local.get $csr)))
    (local.set $colidx (struct.get $CSR $colidx (local.get $csr)))
    (local.set $vals (struct.get $CSR $vals (local.get $csr)))

    (local.set $r (i32.const 0))
    (loop $row_loop
      (if (i32.lt_s (local.get $r) (local.get $n))
        (then
          (local.set $k (array.get $i32arr (local.get $rowptr) (local.get $r)))
          (local.set $end (array.get $i32arr (local.get $rowptr) (i32.add (local.get $r) (i32.const 1))))
          (local.set $end2 (i32.sub (local.get $end) (i32.const 1)))
          (local.set $acc (f64x2.splat (f64.const 0.0)))

          ;; 2-wide relaxed FMA inner loop
          (loop $k2_loop
            (if (i32.lt_s (local.get $k) (local.get $end2))
              (then
                (local.set $va
                  (f64x2.replace_lane 1
                    (f64x2.splat (array.get $f64arr (local.get $vals) (local.get $k)))
                    (array.get $f64arr (local.get $vals) (i32.add (local.get $k) (i32.const 1)))))
                (local.set $vx
                  (f64x2.replace_lane 1
                    (f64x2.splat (array.get $f64arr (local.get $x) (array.get $i32arr (local.get $colidx) (local.get $k))))
                    (array.get $f64arr (local.get $x) (array.get $i32arr (local.get $colidx) (i32.add (local.get $k) (i32.const 1))))))
                (local.set $acc (f64x2.relaxed_madd (local.get $va) (local.get $vx) (local.get $acc)))
                (local.set $k (i32.add (local.get $k) (i32.const 2)))
                (br $k2_loop))))

          (local.set $sum (f64.add (f64x2.extract_lane 0 (local.get $acc)) (f64x2.extract_lane 1 (local.get $acc))))
          ;; Odd tail entry if any
          (if (i32.lt_s (local.get $k) (local.get $end))
            (then
              (local.set $sum
                (f64.add
                  (local.get $sum)
                  (f64.mul
                    (array.get $f64arr (local.get $vals) (local.get $k))
                    (array.get $f64arr (local.get $x) (array.get $i32arr (local.get $colidx) (local.get $k))))))))

          (array.set $f64arr (local.get $y) (local.get $r) (local.get $sum))
          (local.set $r (i32.add (local.get $r) (i32.const 1)))
          (br $row_loop))))
  )

  ;; Typed function reference target: Jacobi diagonal preconditioner z = D^-1 * r
  (func $jacobi_precond_relaxed (type $PrecondFn)
    (param $csr (ref $CSR))
    (param $r (ref $f64arr))
    (param $z (ref $f64arr))

    (local $n i32)
    (local $invd (ref $f64arr))
    (local $i i32)
    (local $vd v128)
    (local $vr v128)
    (local $vp v128)

    (local.set $n (struct.get $CSR $n (local.get $csr)))
    (local.set $invd (struct.get $CSR $inv_diag (local.get $csr)))
    (local.set $i (i32.const 0))
    (loop $p_loop
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (local.set $vd
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $invd) (local.get $i)))
              (array.get $f64arr (local.get $invd) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vr
            (f64x2.replace_lane 1
              (f64x2.splat (array.get $f64arr (local.get $r) (local.get $i)))
              (array.get $f64arr (local.get $r) (i32.add (local.get $i) (i32.const 1)))))
          (local.set $vp (f64x2.mul (local.get $vd) (local.get $vr)))
          (array.set $f64arr (local.get $z) (local.get $i) (f64x2.extract_lane 0 (local.get $vp)))
          (array.set $f64arr (local.get $z) (i32.add (local.get $i) (i32.const 1)) (f64x2.extract_lane 1 (local.get $vp)))
          (local.set $i (i32.add (local.get $i) (i32.const 2)))
          (br $p_loop))))
  )

  ;; ============================================================================
  ;; Preconditioned Conjugate Gradient Solver using call_ref + Relaxed SIMD
  ;; ============================================================================

  (func $solve_pcg
    (param $csr (ref $CSR))
    (param $rhs (ref $f64arr))
    (param $matvec (ref $MatVecFn))
    (param $precond (ref $PrecondFn))
    (param $max_iters i32)
    (result (ref $f64arr) f64 i32)

    (local $n i32)
    (local $work (ref $CGWork))
    (local $x (ref $f64arr))
    (local $r (ref $f64arr))
    (local $z (ref $f64arr))
    (local $p (ref $f64arr))
    (local $Ap (ref $f64arr))
    (local $i i32)
    (local $iter i32)
    (local $b_norm f64)
    (local $r_norm f64)
    (local $rel_res f64)
    (local $rz_old f64)
    (local $rz_new f64)
    (local $pAp f64)
    (local $alpha f64)
    (local $beta f64)

    (local.set $n (struct.get $CSR $n (local.get $csr)))
    (local.set $x (array.new_default $f64arr (local.get $n)))
    (local.set $r (array.new_default $f64arr (local.get $n)))
    (local.set $z (array.new_default $f64arr (local.get $n)))
    (local.set $p (array.new_default $f64arr (local.get $n)))
    (local.set $Ap (array.new_default $f64arr (local.get $n)))
    (local.set $work (struct.new $CGWork (local.get $x) (local.get $r) (local.get $z) (local.get $p) (local.get $Ap)))

    ;; Initial residual r = rhs (since x = 0)
    (local.set $i (i32.const 0))
    (loop $init_r
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (array.set $f64arr (local.get $r) (local.get $i) (array.get $f64arr (local.get $rhs) (local.get $i)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $init_r))))

    (local.set $b_norm (f64.sqrt (call $vec_dot_relaxed (local.get $rhs) (local.get $rhs) (local.get $n))))
    (if (f64.lt (local.get $b_norm) (f64.const 1e-18))
      (then (local.set $b_norm (f64.const 1.0))))

    ;; z = M^-1 * r via typed function reference call_ref $PrecondFn
    (call_ref $PrecondFn (local.get $csr) (local.get $r) (local.get $z) (local.get $precond))

    ;; p = z
    (local.set $i (i32.const 0))
    (loop $init_p
      (if (i32.lt_s (local.get $i) (local.get $n))
        (then
          (array.set $f64arr (local.get $p) (local.get $i) (array.get $f64arr (local.get $z) (local.get $i)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $init_p))))

    (local.set $rz_old (call $vec_dot_relaxed (local.get $r) (local.get $z) (local.get $n)))
    (local.set $rel_res (f64.const 1.0))
    (local.set $iter (i32.const 0))

    (block $done
      (loop $cg_loop
        (br_if $done (i32.ge_s (local.get $iter) (local.get $max_iters)))

        ;; Ap = A * p via typed function reference call_ref $MatVecFn
        (call_ref $MatVecFn (local.get $csr) (local.get $p) (local.get $Ap) (local.get $matvec))

        (local.set $pAp (call $vec_dot_relaxed (local.get $p) (local.get $Ap) (local.get $n)))
        (br_if $done (f64.le (local.get $pAp) (f64.const 1e-30)))

        (local.set $alpha (f64.div (local.get $rz_old) (local.get $pAp)))

        ;; x += alpha * p;  r -= alpha * Ap
        (call $vec_axpy_relaxed (local.get $x) (local.get $p) (local.get $alpha) (local.get $n))
        (call $vec_axpy_relaxed (local.get $r) (local.get $Ap) (f64.neg (local.get $alpha)) (local.get $n))

        (local.set $iter (i32.add (local.get $iter) (i32.const 1)))
        (local.set $r_norm (f64.sqrt (call $vec_dot_relaxed (local.get $r) (local.get $r) (local.get $n))))
        (local.set $rel_res (f64.div (local.get $r_norm) (local.get $b_norm)))
        (br_if $done (f64.lt (local.get $rel_res) (f64.const 1e-10)))

        ;; z = M^-1 * r
        (call_ref $PrecondFn (local.get $csr) (local.get $r) (local.get $z) (local.get $precond))
        (local.set $rz_new (call $vec_dot_relaxed (local.get $r) (local.get $z) (local.get $n)))
        (local.set $beta (f64.div (local.get $rz_new) (local.get $rz_old)))
        (local.set $rz_old (local.get $rz_new))

        ;; p = z + beta * p
        (call $vec_xpay_relaxed (local.get $p) (local.get $z) (local.get $beta) (local.get $n))
        (br $cg_loop)))

    ;; Return (x, final_relative_residual, iters) via Wasm multi-value
    (struct.get $CGWork $x (local.get $work))
    (local.get $rel_res)
    (local.get $iter)
  )

  ;; ============================================================================
  ;; Conformal Energy, Angle Preservation Diagnostics & Unwrap Driver
  ;; ============================================================================

  (func $run_lscm_patch
    (param $grid_n i32)
    (param $surf (ref $SurfaceFn))
    (param $seed i64)
    (result (ref $PatchResult))

    (local $m (ref $Mesh))
    (local $sys (ref $System))
    (local $x (ref $f64arr))
    (local $rel_res f64)
    (local $iters i32)
    (local $nv i32)
    (local $nt i32)
    (local $u_all (ref $f64arr))
    (local $v_all (ref $f64arr))
    (local $dof_map (ref $i32arr))
    (local $pin0 i32)
    (local $v i32)
    (local $d i32)
    (local $t i32)

    ;; Evaluation locals
    (local $v0 i32) (local $v1 i32) (local $v2 i32)
    (local $p0x f64) (local $p0y f64) (local $p0z f64)
    (local $e1x f64) (local $e1y f64) (local $e1z f64)
    (local $e2x f64) (local $e2y f64) (local $e2z f64)
    (local $len1 f64) (local $len2 f64) (local $inv_len1 f64)
    (local $xx f64) (local $xy f64) (local $xz f64)
    (local $nx f64) (local $ny f64) (local $nz f64)
    (local $dbl_area f64) (local $inv_da f64)
    (local $yx f64) (local $yy f64) (local $yz f64)
    (local $x1 f64) (local $x2 f64) (local $y2 f64)
    (local $scale f64)
    (local $u0 f64) (local $u1 f64) (local $u2 f64)
    (local $w0 f64) (local $w1 f64) (local $w2 f64)
    (local $r1 f64) (local $r2 f64)
    (local $energy f64)
    (local $cos3d f64) (local $cos2d f64)
    (local $du1 f64) (local $dv1 f64) (local $du2 f64) (local $dv2 f64)
    (local $lu1 f64) (local $lu2 f64)
    (local $cos_err_sum f64)
    (local $h i64)

    (local.set $m (call $build_patch_mesh (local.get $grid_n) (local.get $surf)))
    (local.set $sys (call $assemble_lscm_system (local.get $m)))

    (call $solve_pcg
      (struct.get $System $csr (local.get $sys))
      (struct.get $System $rhs (local.get $sys))
      (ref.func $csr_matvec_relaxed)
      (ref.func $jacobi_precond_relaxed)
      (i32.const 1200))
    (local.set $iters)
    (local.set $rel_res)
    (local.set $x)

    ;; Reconstruct full per-vertex UV arrays (free + pinned anchors)
    (local.set $nv (struct.get $Mesh $nv (local.get $m)))
    (local.set $nt (struct.get $Mesh $nt (local.get $m)))
    (local.set $pin0 (struct.get $Mesh $pin0 (local.get $m)))
    (local.set $dof_map (struct.get $System $dof_map (local.get $sys)))
    (local.set $u_all (array.new_default $f64arr (local.get $nv)))
    (local.set $v_all (array.new_default $f64arr (local.get $nv)))

    (local.set $h (local.get $seed))
    (local.set $v (i32.const 0))
    (loop $unpack_loop
      (if (i32.lt_s (local.get $v) (local.get $nv))
        (then
          (local.set $d (array.get $i32arr (local.get $dof_map) (local.get $v)))
          (if (i32.ge_s (local.get $d) (i32.const 0))
            (then
              (array.set $f64arr (local.get $u_all) (local.get $v) (array.get $f64arr (local.get $x) (i32.shl (local.get $d) (i32.const 1))))
              (array.set $f64arr (local.get $v_all) (local.get $v) (array.get $f64arr (local.get $x) (i32.add (i32.shl (local.get $d) (i32.const 1)) (i32.const 1)))))
            (else
              (if (i32.eq (local.get $v) (local.get $pin0))
                (then
                  (array.set $f64arr (local.get $u_all) (local.get $v) (struct.get $Mesh $pin0u (local.get $m)))
                  (array.set $f64arr (local.get $v_all) (local.get $v) (struct.get $Mesh $pin0v (local.get $m))))
                (else
                  (array.set $f64arr (local.get $u_all) (local.get $v) (struct.get $Mesh $pin1u (local.get $m)))
                  (array.set $f64arr (local.get $v_all) (local.get $v) (struct.get $Mesh $pin1v (local.get $m)))))))
          (local.set $h (call $mix64 (local.get $h) (call $quantize_f64 (array.get $f64arr (local.get $u_all) (local.get $v)))))
          (local.set $h (call $mix64 (local.get $h) (call $quantize_f64 (array.get $f64arr (local.get $v_all) (local.get $v)))))
          (local.set $v (i32.add (local.get $v) (i32.const 1)))
          (br $unpack_loop))))

    ;; Compute exact LSCM conformal energy and angle-preservation cosine error across all triangles
    (local.set $energy (f64.const 0.0))
    (local.set $cos_err_sum (f64.const 0.0))
    (local.set $t (i32.const 0))
    (loop $eval_loop
      (if (i32.lt_s (local.get $t) (local.get $nt))
        (then
          (local.set $v0 (array.get $i32arr (struct.get $Mesh $t0 (local.get $m)) (local.get $t)))
          (local.set $v1 (array.get $i32arr (struct.get $Mesh $t1 (local.get $m)) (local.get $t)))
          (local.set $v2 (array.get $i32arr (struct.get $Mesh $t2 (local.get $m)) (local.get $t)))

          (local.set $p0x (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v0)))
          (local.set $p0y (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v0)))
          (local.set $p0z (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v0)))

          (local.set $e1x (f64.sub (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v1)) (local.get $p0x)))
          (local.set $e1y (f64.sub (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v1)) (local.get $p0y)))
          (local.set $e1z (f64.sub (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v1)) (local.get $p0z)))

          (local.set $e2x (f64.sub (array.get $f64arr (struct.get $Mesh $px (local.get $m)) (local.get $v2)) (local.get $p0x)))
          (local.set $e2y (f64.sub (array.get $f64arr (struct.get $Mesh $py (local.get $m)) (local.get $v2)) (local.get $p0y)))
          (local.set $e2z (f64.sub (array.get $f64arr (struct.get $Mesh $pz (local.get $m)) (local.get $v2)) (local.get $p0z)))

          (local.set $len1
            (f64.sqrt (f64.add (f64.add (f64.mul (local.get $e1x) (local.get $e1x)) (f64.mul (local.get $e1y) (local.get $e1y))) (f64.mul (local.get $e1z) (local.get $e1z)))))
          (local.set $len2
            (f64.sqrt (f64.add (f64.add (f64.mul (local.get $e2x) (local.get $e2x)) (f64.mul (local.get $e2y) (local.get $e2y))) (f64.mul (local.get $e2z) (local.get $e2z)))))
          (local.set $inv_len1 (f64.div (f64.const 1.0) (local.get $len1)))
          (local.set $xx (f64.mul (local.get $e1x) (local.get $inv_len1)))
          (local.set $xy (f64.mul (local.get $e1y) (local.get $inv_len1)))
          (local.set $xz (f64.mul (local.get $e1z) (local.get $inv_len1)))

          (local.set $nx (f64.sub (f64.mul (local.get $e1y) (local.get $e2z)) (f64.mul (local.get $e1z) (local.get $e2y))))
          (local.set $ny (f64.sub (f64.mul (local.get $e1z) (local.get $e2x)) (f64.mul (local.get $e1x) (local.get $e2z))))
          (local.set $nz (f64.sub (f64.mul (local.get $e1x) (local.get $e2y)) (f64.mul (local.get $e1y) (local.get $e2x))))
          (local.set $dbl_area
            (f64.sqrt (f64.add (f64.add (f64.mul (local.get $nx) (local.get $nx)) (f64.mul (local.get $ny) (local.get $ny))) (f64.mul (local.get $nz) (local.get $nz)))))
          (local.set $inv_da (f64.div (f64.const 1.0) (local.get $dbl_area)))
          (local.set $nx (f64.mul (local.get $nx) (local.get $inv_da)))
          (local.set $ny (f64.mul (local.get $ny) (local.get $inv_da)))
          (local.set $nz (f64.mul (local.get $nz) (local.get $inv_da)))

          (local.set $yx (f64.sub (f64.mul (local.get $ny) (local.get $xz)) (f64.mul (local.get $nz) (local.get $xy))))
          (local.set $yy (f64.sub (f64.mul (local.get $nz) (local.get $xx)) (f64.mul (local.get $nx) (local.get $xz))))
          (local.set $yz (f64.sub (f64.mul (local.get $nx) (local.get $xy)) (f64.mul (local.get $ny) (local.get $xx))))

          (local.set $x1 (local.get $len1))
          (local.set $x2 (f64.add (f64.add (f64.mul (local.get $e2x) (local.get $xx)) (f64.mul (local.get $e2y) (local.get $xy))) (f64.mul (local.get $e2z) (local.get $xz))))
          (local.set $y2 (f64.add (f64.add (f64.mul (local.get $e2x) (local.get $yx)) (f64.mul (local.get $e2y) (local.get $yy))) (f64.mul (local.get $e2z) (local.get $yz))))
          (local.set $scale (f64.div (f64.const 1.0) (f64.sqrt (local.get $dbl_area))))

          (local.set $u0 (array.get $f64arr (local.get $u_all) (local.get $v0)))
          (local.set $u1 (array.get $f64arr (local.get $u_all) (local.get $v1)))
          (local.set $u2 (array.get $f64arr (local.get $u_all) (local.get $v2)))
          (local.set $w0 (array.get $f64arr (local.get $v_all) (local.get $v0)))
          (local.set $w1 (array.get $f64arr (local.get $v_all) (local.get $v1)))
          (local.set $w2 (array.get $f64arr (local.get $v_all) (local.get $v2)))

          ;; Cauchy-Riemann residuals R1, R2
          (local.set $r1
            (f64.mul (local.get $scale)
              (f64.sub
                (f64.mul (local.get $y2) (f64.sub (local.get $u1) (local.get $u0)))
                (f64.add
                  (f64.mul (f64.sub (local.get $x2) (local.get $x1)) (local.get $w0))
                  (f64.add
                    (f64.mul (f64.neg (local.get $x2)) (local.get $w1))
                    (f64.mul (local.get $x1) (local.get $w2)))))))
          (local.set $r2
            (f64.mul (local.get $scale)
              (f64.add
                (f64.add
                  (f64.mul (f64.sub (local.get $x2) (local.get $x1)) (local.get $u0))
                  (f64.add
                    (f64.mul (f64.neg (local.get $x2)) (local.get $u1))
                    (f64.mul (local.get $x1) (local.get $u2))))
                (f64.mul (local.get $y2) (f64.sub (local.get $w1) (local.get $w0))))))
          (local.set $energy
            (f64.add (local.get $energy) (f64.add (f64.mul (local.get $r1) (local.get $r1)) (f64.mul (local.get $r2) (local.get $r2)))))

          ;; Compare corner-0 angle cosine in 3D vs 2D UV chart
          (local.set $cos3d (f64.div (local.get $x2) (local.get $len2)))
          (local.set $du1 (f64.sub (local.get $u1) (local.get $u0)))
          (local.set $dv1 (f64.sub (local.get $w1) (local.get $w0)))
          (local.set $du2 (f64.sub (local.get $u2) (local.get $u0)))
          (local.set $dv2 (f64.sub (local.get $w2) (local.get $w0)))
          (local.set $lu1 (f64.sqrt (f64.add (f64.mul (local.get $du1) (local.get $du1)) (f64.mul (local.get $dv1) (local.get $dv1)))))
          (local.set $lu2 (f64.sqrt (f64.add (f64.mul (local.get $du2) (local.get $du2)) (f64.mul (local.get $dv2) (local.get $dv2)))))
          (local.set $cos2d
            (f64.div
              (f64.add (f64.mul (local.get $du1) (local.get $du2)) (f64.mul (local.get $dv1) (local.get $dv2)))
              (f64.mul (local.get $lu1) (local.get $lu2))))
          (local.set $cos_err_sum
            (f64.add (local.get $cos_err_sum) (f64.abs (f64.sub (local.get $cos3d) (local.get $cos2d)))))

          (local.set $t (i32.add (local.get $t) (i32.const 1)))
          (br $eval_loop))))

    (local.set $h (call $mix64 (local.get $h) (call $quantize_f64 (local.get $energy))))
    (local.set $h (call $mix64 (local.get $h) (call $quantize_f64 (f64.div (local.get $cos_err_sum) (f64.convert_i32_s (local.get $nt))))))
    (local.set $h (call $mix64 (local.get $h) (i64.extend_i32_u (local.get $iters))))

    (struct.new $PatchResult
      (local.get $energy)
      (f64.div (local.get $cos_err_sum) (f64.convert_i32_s (local.get $nt)))
      (local.get $rel_res)
      (local.get $iters)
      (local.get $h)
    )
  )

  ;; ============================================================================
  ;; Exported Benchmark Entry Point
  ;; ============================================================================

  (func (export "benchmark") (result i64)
    (local $r0 (ref $PatchResult))
    (local $r1 (ref $PatchResult))
    (local $r2 (ref $PatchResult))
    (local $acc i64)

    ;; Patch 0: 24x24 hemispherical dome with radial ripples (576 verts, 1058 tris, 1148 DOFs)
    (local.set $r0 (call $run_lscm_patch (i32.const 24) (ref.func $surf_dome) (i64.const 0x15C4_0001_D04E_0001)))
    (if (f64.gt (struct.get $PatchResult $residual (local.get $r0)) (f64.const 1e-8))
      (then (return (i64.const 0xDEAD4001))))
    (if (f64.gt (struct.get $PatchResult $mean_cos_err (local.get $r0)) (f64.const 0.08))
      (then (return (i64.const 0xDEAD4002))))

    ;; Patch 1: 26x26 hyperbolic paraboloid saddle (676 verts, 1250 tris, 1348 DOFs)
    (local.set $r1 (call $run_lscm_patch (i32.const 26) (ref.func $surf_saddle) (i64.const 0x15C4_0002_5ADD_0002)))
    (if (f64.gt (struct.get $PatchResult $residual (local.get $r1)) (f64.const 1e-8))
      (then (return (i64.const 0xDEAD4003))))
    (if (f64.gt (struct.get $PatchResult $mean_cos_err (local.get $r1)) (f64.const 0.08))
      (then (return (i64.const 0xDEAD4004))))

    ;; Patch 2: 22x22 multi-peak organic shell (484 verts, 882 tris, 964 DOFs)
    (local.set $r2 (call $run_lscm_patch (i32.const 22) (ref.func $surf_shell) (i64.const 0x15C4_0003_54E1_0003)))
    (if (f64.gt (struct.get $PatchResult $residual (local.get $r2)) (f64.const 1e-8))
      (then (return (i64.const 0xDEAD4005))))
    (if (f64.gt (struct.get $PatchResult $mean_cos_err (local.get $r2)) (f64.const 0.08))
      (then (return (i64.const 0xDEAD4006))))

    (local.set $acc (i64.const 0xC04F_084A_15C4_2026))
    (local.set $acc (call $mix64 (local.get $acc) (struct.get $PatchResult $hash (local.get $r0))))
    (local.set $acc (call $mix64 (local.get $acc) (struct.get $PatchResult $hash (local.get $r1))))
    (local.set $acc (call $mix64 (local.get $acc) (struct.get $PatchResult $hash (local.get $r2))))
    (local.get $acc)
  )
)

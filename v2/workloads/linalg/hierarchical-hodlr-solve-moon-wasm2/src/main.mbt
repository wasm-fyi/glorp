// Exported Benchmark Entrypoint: HODLR Boundary-Integral Solver (ACA+ + Hierarchical Woodbury)

fn fnv_mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quant_i64(x : Double) -> UInt64 {
  let q = (x * 100000.0 + 0.5).floor().to_int64()
  q.reinterpret_as_uint64()
}

/// Exact dense kernel matvec y = K_exact * x for end-to-end ACA+ approximation verification
fn exact_kernel_matvec(
  pts : Array[Point2D],
  x : Array[Double],
  kernel : (Point2D, Point2D, Int, Int) -> Double,
) -> Array[Double] {
  let n = pts.length()
  let y = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let pi = pts[i]
    let mut sum = 0.0
    for j = 0; j < n; j = j + 1 {
      sum = sum + kernel(pi, pts[j], i, j) * x[j]
    }
    y[i] = sum
  }
  y
}

fn run_bie_case(
  pts : Array[Point2D],
  leaf_size : Int,
  eps : Double,
  max_rank : Int,
  kernel : (Point2D, Point2D, Int, Int) -> Double,
  rng : Ref[UInt64],
  buf : @buffer.Buffer,
  seed_h : UInt64,
) -> UInt64 {
  let n = pts.length()
  // 1. PCA recursive spatial clustering so off-diagonal blocks are well-separated
  cluster_points_recursive(pts, 0, n, leaf_size)

  // 2. Build recursive HODLR tree with ACA+ compression & MGS recompression
  let tree = build_hodlr(pts, 0, n, leaf_size, eps, max_rank, kernel)
  let (leaves, internals, total_rank, comp_entries) = hodlr_stats(tree)

  // 3. Direct O(n log^2 n) bottom-up Woodbury factorization
  hodlr_factorize(tree)

  let mut h = seed_h
  h = fnv_mix64(h, leaves.to_uint64())
  h = fnv_mix64(h, internals.to_uint64())
  h = fnv_mix64(h, total_rank.to_uint64())
  h = fnv_mix64(h, comp_entries.to_uint64())
  buf.write_int_le(leaves)
  buf.write_int_le(internals)
  buf.write_int_le(total_rank)
  buf.write_int_le(comp_entries)

  // 4. Solve 4 smooth + oscillatory boundary-integral RHS vectors
  for rhs_idx = 0; rhs_idx < 4; rhs_idx = rhs_idx + 1 {
    let b = Array::make(n, 0.0)
    let freq = (rhs_idx + 1).to_double()
    for i = 0; i < n; i = i + 1 {
      let p = pts[i]
      let noise = (next_unit_f64(rng) - 0.5) * 0.25
      b[i] = @math.sin(freq * p.x + 0.3) + @math.cos(freq * p.y - 0.5) + noise
    }

    let x = hodlr_solve_refined(tree, b, 1)
    let hx = hodlr_matvec(tree, x)
    let b_norm = vec_norm2(b)
    let hodlr_rel = vec_diff_norm2(hx, b) / (b_norm + 1.0e-15)

    // Verify exact HODLR solve accuracy (< 1e-9)
    if hodlr_rel > 1.0e-9 {
      panic()
    }

    // On first RHS, also verify against the uncompressed exact dense kernel matrix!
    if rhs_idx == 0 {
      let kx = exact_kernel_matvec(pts, x, kernel)
      let exact_rel = vec_diff_norm2(kx, b) / (b_norm + 1.0e-15)
      if exact_rel > 1.0e-3 {
        panic()
      }
      h = fnv_mix64(h, if exact_rel < 1.0e-4 { 1UL } else { 0UL })
    }

    // Mix quantized solution vector entries into checksum
    for i = 0; i < n; i = i + 4 {
      let q = quant_i64(x[i])
      h = fnv_mix64(h, q)
      buf.write_uint64_le(q)
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x484F_444C_5233_2026UL }
  let buf = Buffer(capacity=4096)
  let mut h = 14695981039346656037UL

  // Case 1: 192-point star acoustic scatterer with Yukawa screened Coulomb kernel
  let pts1 = gen_star_contour(192)
  let k1 = make_yukawa_kernel(0.65, 0.12, 2.8)
  h = run_bie_case(pts1, 16, 1.0e-5, 22, k1, rng, buf, h)

  // Case 2: 192-point two-ellipse Dirichlet boundary with regularized 2D Laplace log kernel
  let pts2 = gen_two_ellipses(192)
  let k2 = make_laplace_log_kernel(0.05, 3.2)
  h = run_bie_case(pts2, 16, 1.0e-5, 22, k2, rng, buf, h)

  // Case 3: 192-point curved airfoil contour with inverse multiquadric RBF kernel
  let pts3 = gen_airfoil_spiral(192)
  let k3 = make_multiquadric_kernel(0.32, 2.4)
  h = run_bie_case(pts3, 16, 1.0e-5, 22, k3, rng, buf, h)

  // Fold serialized buffer bytes into final FNV-1a checksum
  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv_mix64(h, bytes[i].to_uint64())
  }
  h
}

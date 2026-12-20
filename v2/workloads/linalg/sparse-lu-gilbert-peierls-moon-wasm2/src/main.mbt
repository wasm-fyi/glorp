// ============================================================================
// Gilbert-Peierls Sparse LU Factorization Engine - Benchmark Entrypoint
// Pure, idempotent, zero imports, Wasm 3.0 GC + typed function references.
// ============================================================================

fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let scaled = x * scale
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  clamped.round().to_int64().reinterpret_as_uint64()
}

fn run_case(bc : BenchmarkCase, h_in : UInt64) -> UInt64 {
  let mut h = hash_mix(h_in, bc.id.to_uint64())
  let n = bc.matrix.ncols

  // Optional Ruiz row/column equilibration before AMD + sparse LU
  let (work_a, work_b, dr, dc) = if bc.use_equilibration {
    let eq = bc.matrix.ruiz_equilibrate(4)
    let sb = Array::make(n, 0.0)
    for i = 0; i < n; i = i + 1 {
      sb[i] = eq.dr[i] * bc.rhs[i]
    }
    (eq.scaled_a, sb, eq.dr, eq.dc)
  } else {
    (bc.matrix, bc.rhs, Array::make(n, 1.0), Array::make(n, 1.0))
  }

  // 1. Symbolic AMD fill-reducing column ordering
  let amd = compute_amd_ordering(work_a)
  let aq = work_a.permute_cols(amd.perm)

  // 2. Symbolic elimination tree analysis on permuted matrix
  let (_etree_parent, etree_h, etree_paths) = symbolic_etree_analysis(aq)

  // 3. Gilbert-Peierls left-looking numeric sparse LU with threshold pivoting
  let pivot_policy = make_threshold_pivot_policy(bc.pivot_tol)
  let factors = sparse_lu_gilbert_peierls(aq, amd.perm, pivot_policy)

  // 4. Triangular solve + iterative refinement + Hager-Higham 1-norm condition estimate
  let report = solve_and_refine(work_a, factors, work_b, 2)

  // Undo column equilibration scaling: x = Dc * x_scaled
  let x_sol = Array::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    x_sol[i] = dc[i] * report.x[i]
  }
  let _ = dr

  // Measure forward error against planted exact solution x_true and original residual
  let mut max_fwd_err = 0.0
  let mut x_true_inf = 0.0
  for i = 0; i < n; i = i + 1 {
    let err = abs_f64(x_sol[i] - bc.x_true[i])
    if err > max_fwd_err {
      max_fwd_err = err
    }
    let at = abs_f64(bc.x_true[i])
    if at > x_true_inf {
      x_true_inf = at
    }
  }
  let rel_fwd_err = max_fwd_err / (x_true_inf + 1.0e-30)

  // Verify solve actually converged to high accuracy (fail loudly if solver broke)
  if !(rel_fwd_err < 1.0e-6 && report.backward_err < 1.0e-8) {
    abort("sparse LU solver failed accuracy check")
  }
  let converged_ok : UInt64 = 1UL

  // Mix structural factorization stats, AMD metrics, and quantized solution samples
  h = hash_mix(h, converged_ok)
  h = hash_mix(h, bc.matrix.nnz().to_uint64())
  h = hash_mix(h, factors.nnz_l.to_uint64())
  h = hash_mix(h, factors.nnz_u.to_uint64())
  h = hash_mix(h, factors.diag_pivots.to_uint64())
  h = hash_mix(h, factors.offdiag_pivots.to_uint64())
  h = hash_mix(h, factors.total_dfs_nodes.to_uint64())
  h = hash_mix(h, amd.supervars_merged.to_uint64())
  h = hash_mix(h, amd.elements_absorbed.to_uint64())
  h = hash_mix(h, amd.max_clique_size.to_uint64())
  h = hash_mix(h, amd.etree_height.to_uint64())
  h = hash_mix(h, etree_h.to_uint64())
  h = hash_mix(h, etree_paths.to_uint64())
  h = hash_mix(h, quantize_f64(report.cond1_est, 100.0))

  // Sample AMD permutation and solved vector entries
  let step = if n > 32 { n / 32 } else { 1 }
  let mut i = 0
  while i < n {
    h = hash_mix(h, amd.perm[i].to_uint64())
    h = hash_mix(h, quantize_f64(x_sol[i], 100000.0))
    i = i + step
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // 1. 2D Anisotropic Convection-Diffusion (22x22 = 484 unknowns)
  h = run_case(build_convection_diffusion_2d(22, 22), h)

  // 2. 3D Helical Advection-Diffusion (8x8x8 = 512 unknowns)
  h = run_case(build_advection_3d(8, 8, 8), h)

  // 3. Indefinite MNA Analog Circuit Netlist (256 nodes + 64 branches = 320 unknowns)
  h = run_case(build_mna_circuit(256, 64), h)

  // 4. Coupled 2-DOF Thermo-Mechanical FEM (15x12x2 = 360 unknowns)
  h = run_case(build_thermo_mechanical_fem(15, 12), h)

  // 5. Bordered Arrowhead Schur System (300 unknowns, 8 dense border rows/cols)
  h = run_case(build_bordered_arrowhead(300, 8), h)

  h
}

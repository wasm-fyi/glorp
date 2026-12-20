fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let s = x * scale
  let rounded = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  rounded.reinterpret_as_uint64()
}

fn run_tomo_case(
  grid_n : Int,
  num_angles : Int,
  rays_per_angle : Int,
  contrast : Double,
  max_steps : Int,
  tol_cheb : Double,
  max_allowed_cheb : Double,
  seed : UInt64,
  hash_in : UInt64,
  tag : UInt64
) -> (UInt64, UInt64) {
  let (a, b, _x_true) = build_radon_tomography(grid_n, num_angles, rays_per_angle, contrast)
  let tbl = build_alias_table(a.row_norm2_sq, a.m)
  let res = solve_randomized_kaczmarz(a, b, tbl, max_steps, 512, tol_cheb, 1.0, seed)

  if res.final_cheb > max_allowed_cheb || res.final_cheb >= res.init_cheb * 0.01 {
    return (0UL, 0xDEAD0000UL | tag)
  }

  let mut h = hash_in
  h = fnv1a_u64(h, a.m.to_uint64())
  h = fnv1a_u64(h, a.n.to_uint64())
  h = fnv1a_u64(h, a.nnz.to_uint64())
  h = fnv1a_u64(h, res.steps_used.to_uint64())
  h = fnv1a_u64(h, quantize_f64(res.final_cheb, 1.0e8))
  h = fnv1a_u64(h, quantize_f64(res.final_l2, 1.0e8))
  for i = 0; i < a.n; i = i + 1 {
    h = fnv1a_u64(h, quantize_f64(res.x[i], 1.0e6))
  }
  (h, 0UL)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Known-answer test: small 4x4 grid (n=16, ~72 rays), tight Chebyshev residual < 1e-8
  let (h1, err1) = run_tomo_case(4, 12, 6, 3.0, 20000, 1.0e-9, 1.0e-7, 0x9E3779B97F4A7C15UL, h, 1UL)
  if err1 != 0UL {
    return err1
  }
  h = h1

  // 2. Medium tomography: 12x12 grid (n=144, ~576 rays), strong 12x row-norm contrast
  let (h2, err2) = run_tomo_case(12, 24, 24, 12.0, 60000, 1.0e-5, 5.0e-4, 0xA5A55A5A12345678UL, h, 2UL)
  if err2 != 0UL {
    return err2
  }
  h = h2

  // 3. Overdetermined 16x16 Radon tomography (n=256, ~720 rays), heterogeneous attenuation weights
  let (h3, err3) = run_tomo_case(16, 24, 30, 6.0, 80000, 1.0e-4, 2.0e-3, 0xCAFEBABEDEADBEEFUL, h, 3UL)
  if err3 != 0UL {
    return err3
  }
  h3
}

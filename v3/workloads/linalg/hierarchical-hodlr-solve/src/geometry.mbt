// Boundary-integral 2D geometries, kernel closures, and recursive PCA spatial clustering

pub fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn next_unit_f64(state : Ref[UInt64]) -> Double {
  let u = splitmix64(state) >> 11
  u.to_double() * 0.00000000000000011102230246251565 // 2^-53
}

/// Star-shaped closed acoustic boundary contour
pub fn gen_star_contour(n : Int) -> Array[Point2D] {
  let pts : Array[Point2D] = Array::make(n, { x: 0.0, y: 0.0 })
  let two_pi = 6.283185307179586
  for i = 0; i < n; i = i + 1 {
    let th = two_pi * i.to_double() / n.to_double()
    let rad = 1.0 + 0.24 * @math.cos(5.0 * th) + 0.11 * @math.sin(3.0 * th)
    pts[i] = { x: rad * @math.cos(th), y: rad * @math.sin(th) }
  }
  pts
}

/// Two separated elliptical boundary obstacles
pub fn gen_two_ellipses(n : Int) -> Array[Point2D] {
  let pts : Array[Point2D] = Array::make(n, { x: 0.0, y: 0.0 })
  let half = n / 2
  let two_pi = 6.283185307179586
  for i = 0; i < half; i = i + 1 {
    let th = two_pi * i.to_double() / half.to_double()
    pts[i] = { x: -1.45 + 0.85 * @math.cos(th), y: 0.62 * @math.sin(th) }
  }
  for i = 0; i < n - half; i = i + 1 {
    let th = two_pi * i.to_double() / (n - half).to_double()
    pts[half + i] = {
      x: 1.45 + 0.72 * @math.cos(th),
      y: 0.25 + 0.90 * @math.sin(th),
    }
  }
  pts
}

/// Curved spiral / airfoil-like boundary
pub fn gen_airfoil_spiral(n : Int) -> Array[Point2D] {
  let pts : Array[Point2D] = Array::make(n, { x: 0.0, y: 0.0 })
  let two_pi = 6.283185307179586
  for i = 0; i < n; i = i + 1 {
    let s = i.to_double() / n.to_double()
    let th = two_pi * s
    let cx = 1.6 * @math.cos(th)
    let cy = 0.55 * @math.sin(th) + 0.18 * @math.sin(2.0 * th)
    pts[i] = { x: cx, y: cy }
  }
  pts
}

/// Recursive principal-axis spatial bisection clustering (in-place reordering of pts[lo .. hi))
pub fn cluster_points_recursive(
  pts : Array[Point2D],
  lo : Int,
  hi : Int,
  leaf_size : Int,
) -> Unit {
  let count = hi - lo
  if count <= leaf_size {
    return
  }
  // Compute centroid
  let mut mx = 0.0
  let mut my = 0.0
  for i = lo; i < hi; i = i + 1 {
    mx = mx + pts[i].x
    my = my + pts[i].y
  }
  let inv_c = 1.0 / count.to_double()
  mx = mx * inv_c
  my = my * inv_c

  // 2x2 covariance principal eigenvector
  let mut cxx = 0.0
  let mut cxy = 0.0
  let mut cyy = 0.0
  for i = lo; i < hi; i = i + 1 {
    let dx = pts[i].x - mx
    let dy = pts[i].y - my
    cxx = cxx + dx * dx
    cxy = cxy + dx * dy
    cyy = cyy + dy * dy
  }

  let mut vx = 1.0
  let mut vy = 0.0
  if cxy.abs() > 1.0e-12 {
    let diff = cxx - cyy
    let disc = (diff * diff + 4.0 * cxy * cxy).sqrt()
    let lam = 0.5 * (cxx + cyy + disc)
    vx = cxy
    vy = lam - cxx
    let nrm = (vx * vx + vy * vy).sqrt()
    if nrm > 1.0e-12 {
      vx = vx / nrm
      vy = vy / nrm
    }
  } else if cyy > cxx {
    vx = 0.0
    vy = 1.0
  }

  // Sort pts[lo .. hi) by projection onto (vx, vy) via deterministic quicksort/insertion
  sort_by_projection(pts, lo, hi - 1, vx, vy)

  let mid = lo + count / 2
  cluster_points_recursive(pts, lo, mid, leaf_size)
  cluster_points_recursive(pts, mid, hi, leaf_size)
}

fn proj(p : Point2D, vx : Double, vy : Double) -> Double {
  p.x * vx + p.y * vy
}

fn sort_by_projection(
  pts : Array[Point2D],
  lo : Int,
  hi : Int,
  vx : Double,
  vy : Double,
) -> Unit {
  if hi - lo <= 12 {
    for i = lo + 1; i <= hi; i = i + 1 {
      let key = pts[i]
      let kp = proj(key, vx, vy)
      let mut j = i - 1
      while j >= lo && proj(pts[j], vx, vy) > kp {
        pts[j + 1] = pts[j]
        j = j - 1
      }
      pts[j + 1] = key
    }
    return
  }
  let mid = lo + (hi - lo) / 2
  let pivot = proj(pts[mid], vx, vy)
  let mut i = lo
  let mut j = hi
  while i <= j {
    while proj(pts[i], vx, vy) < pivot {
      i = i + 1
    }
    while proj(pts[j], vx, vy) > pivot {
      j = j - 1
    }
    if i <= j {
      let tmp = pts[i]
      pts[i] = pts[j]
      pts[j] = tmp
      i = i + 1
      j = j - 1
    }
  }
  if lo < j {
    sort_by_projection(pts, lo, j, vx, vy)
  }
  if i < hi {
    sort_by_projection(pts, i, hi, vx, vy)
  }
}

/// Screened Coulomb / Yukawa boundary-integral Fredholm kernel
pub fn make_yukawa_kernel(
  kappa : Double,
  reg : Double,
  diag_shift : Double,
) -> (Point2D, Point2D, Int, Int) -> Double {
  fn(p : Point2D, q : Point2D, i : Int, j : Int) -> Double {
    if i == j {
      return diag_shift
    }
    let dx = p.x - q.x
    let dy = p.y - q.y
    let r = (dx * dx + dy * dy).sqrt()
    @math.exp(-kappa * r) / (r + reg)
  }
}

/// Regularized 2D Laplace logarithmic single-layer kernel
pub fn make_laplace_log_kernel(
  reg2 : Double,
  diag_shift : Double,
) -> (Point2D, Point2D, Int, Int) -> Double {
  fn(p : Point2D, q : Point2D, i : Int, j : Int) -> Double {
    if i == j {
      return diag_shift
    }
    let dx = p.x - q.x
    let dy = p.y - q.y
    let r2 = dx * dx + dy * dy
    -0.14 * @math.ln(r2 + reg2) + 0.42 / (1.0 + r2)
  }
}

/// Inverse multiquadric RBF kernel
pub fn make_multiquadric_kernel(
  c2 : Double,
  diag_shift : Double,
) -> (Point2D, Point2D, Int, Int) -> Double {
  fn(p : Point2D, q : Point2D, i : Int, j : Int) -> Double {
    if i == j {
      return diag_shift
    }
    let dx = p.x - q.x
    let dy = p.y - q.y
    let r2 = dx * dx + dy * dy
    1.0 / (r2 + c2).sqrt()
  }
}

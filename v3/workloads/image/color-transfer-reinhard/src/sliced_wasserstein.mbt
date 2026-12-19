priv struct ProjSample {
  val : Double
  idx : Int
}

fn sort_proj_samples(arr : Array[ProjSample]) -> Unit {
  // Bottom-up iterative merge sort for guaranteed O(N log N) worst-case & zero deep recursion
  let n = arr.length()
  let tmp : Array[ProjSample] = Array::make(n, { val: 0.0, idx: 0 })
  let mut width = 1
  while width < n {
    let mut i = 0
    while i < n {
      let left = i
      let mid = if i + width < n { i + width } else { n }
      let right = if i + 2 * width < n { i + 2 * width } else { n }
      let mut l = left
      let mut r = mid
      let mut k = left
      while l < mid && r < right {
        if arr[l].val <= arr[r].val {
          tmp[k] = arr[l]
          l = l + 1
        } else {
          tmp[k] = arr[r]
          r = r + 1
        }
        k = k + 1
      }
      while l < mid {
        tmp[k] = arr[l]
        l = l + 1
        k = k + 1
      }
      while r < right {
        tmp[k] = arr[r]
        r = r + 1
        k = k + 1
      }
      for p = left; p < right; p = p + 1 {
        arr[p] = tmp[p]
      }
      i = i + 2 * width
    }
    width = width * 2
  }
}

fn norm3(v : Color3) -> Color3 {
  let len = (v.c0 * v.c0 + v.c1 * v.c1 + v.c2 * v.c2).sqrt()
  if len < 1.0e-12 {
    { c0: 1.0, c1: 0.0, c2: 0.0 }
  } else {
    { c0: v.c0 / len, c1: v.c1 / len, c2: v.c2 / len }
  }
}

fn cross3(a : Color3, b : Color3) -> Color3 {
  {
    c0: a.c1 * b.c2 - a.c2 * b.c1,
    c1: a.c2 * b.c0 - a.c0 * b.c2,
    c2: a.c0 * b.c1 - a.c1 * b.c0,
  }
}

/// Generates a deterministic quasi-random 3D orthonormal frame via golden-ratio spherical spiral + Gram-Schmidt.
fn make_orthonormal_basis(iter : Int) -> (Color3, Color3, Color3) {
  let golden = 2.399963229728653
  let t = (iter.to_double() + 0.5) / 14.0
  let z = 1.0 - 2.0 * t
  let r = m_max(0.0, 1.0 - z * z).sqrt()
  let phi = iter.to_double() * golden + 0.7
  let u0 = norm3({ c0: r * m_cos(phi), c1: r * m_sin(phi), c2: z })

  let aux = if m_abs(u0.c0) < 0.8 {
    { c0: 1.0, c1: 0.3, c2: -0.2 }
  } else {
    { c0: -0.2, c1: 1.0, c2: 0.4 }
  }
  let u1 = norm3(cross3(u0, aux))
  let u2 = norm3(cross3(u0, u1))
  (u0, u1, u2)
}

/// Stage 2: Iterative 3D Sliced Wasserstein Optimal Transport color distribution matching.
/// Returns (graded_pixels, initial_w2, final_w2).
fn sliced_wasserstein_transfer(
  src_init : Array[Color3],
  ref_pts : Array[Color3],
  iters : Int
) -> (Array[Color3], Double, Double) {
  let n = src_init.length()
  let cur : Array[Color3] = Array::make(n, { c0: 0.0, c1: 0.0, c2: 0.0 })
  for i = 0; i < n; i = i + 1 {
    cur[i] = { c0: src_init[i].c0, c1: src_init[i].c1, c2: src_init[i].c2 }
  }

  let src_proj : Array[ProjSample] = Array::make(n, { val: 0.0, idx: 0 })
  let ref_proj : Array[ProjSample] = Array::make(n, { val: 0.0, idx: 0 })
  let delta : Array[Color3] = Array::make(n, { c0: 0.0, c1: 0.0, c2: 0.0 })

  let mut init_w2 = 0.0
  let mut final_w2 = 0.0

  for it = 0; it < iters; it = it + 1 {
    let (u0, u1, u2) = make_orthonormal_basis(it)
    let axes = [u0, u1, u2]

    for i = 0; i < n; i = i + 1 {
      delta[i] = { c0: 0.0, c1: 0.0, c2: 0.0 }
    }

    let mut w2_sq = 0.0
    for a = 0; a < 3; a = a + 1 {
      let ax = axes[a]
      for i = 0; i < n; i = i + 1 {
        let sp = cur[i]
        let rp = ref_pts[i]
        src_proj[i] = { val: sp.c0 * ax.c0 + sp.c1 * ax.c1 + sp.c2 * ax.c2, idx: i }
        ref_proj[i] = { val: rp.c0 * ax.c0 + rp.c1 * ax.c1 + rp.c2 * ax.c2, idx: i }
      }
      sort_proj_samples(src_proj)
      sort_proj_samples(ref_proj)

      for k = 0; k < n; k = k + 1 {
        let diff = ref_proj[k].val - src_proj[k].val
        w2_sq = w2_sq + diff * diff
        let orig = src_proj[k].idx
        let d = delta[orig]
        delta[orig] = {
          c0: d.c0 + diff * ax.c0,
          c1: d.c1 + diff * ax.c1,
          c2: d.c2 + diff * ax.c2,
        }
      }
    }

    let w2 = (w2_sq / (3.0 * n.to_double())).sqrt()
    if it == 0 { init_w2 = w2 }
    final_w2 = w2

    // Relaxed displacement update across the 3 orthogonal axes
    let step = 0.75
    for i = 0; i < n; i = i + 1 {
      let p = cur[i]
      let d = delta[i]
      cur[i] = {
        c0: m_clamp(p.c0 + step * d.c0, 0.0, 1.0),
        c1: m_clamp(p.c1 + step * d.c1, 0.0, 1.0),
        c2: m_clamp(p.c2 + step * d.c2, 0.0, 1.0),
      }
    }
  }

  (cur, init_w2, final_w2)
}

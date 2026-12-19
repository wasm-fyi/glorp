// Petri Net representation, Omega arithmetic, and Farkas Place-Invariant solver

#derive(Eq, Hash)
priv enum OmegaVal {
  Fin(Int)
  Omega
}

fn omega_le(a : OmegaVal, b : OmegaVal) -> Bool {
  match (a, b) {
    (_, Omega) => true
    (Omega, Fin(_)) => false
    (Fin(x), Fin(y)) => x <= y
  }
}

fn omega_lt(a : OmegaVal, b : OmegaVal) -> Bool {
  match (a, b) {
    (Fin(_), Omega) => true
    (Omega, _) => false
    (Fin(x), Fin(y)) => x < y
  }
}

fn omega_add(a : OmegaVal, delta : Int) -> OmegaVal {
  match a {
    Omega => Omega
    Fin(x) => Fin(x + delta)
  }
}

priv struct PetriNet {
  num_places : Int
  num_trans : Int
  pre : Array[Array[Int]]  // [trans][place]
  post : Array[Array[Int]] // [trans][place]
  m0 : Array[Int]
}

fn gcd_i64(a : Int64, b : Int64) -> Int64 {
  let mut x = if a < 0L { -a } else { a }
  let mut y = if b < 0L { -b } else { b }
  while y != 0L {
    let t = x % y
    x = y
    y = t
  }
  if x == 0L { 1L } else { x }
}

fn is_support_superset(cand : Array[Int64], existing : Array[Int64]) -> Bool {
  // Returns true if support(existing) is a subset of support(cand)
  for i = 0; i < cand.length(); i = i + 1 {
    if existing[i] != 0L && cand[i] == 0L {
      return false
    }
  }
  true
}

// Farkas algorithm: computes minimal semi-positive P-invariants y >= 0 such that y^T * C = 0
fn compute_p_invariants(net : PetriNet) -> Array[Array[Int64]] {
  let np = net.num_places
  let nt = net.num_trans

  // Row i has [C_row (nt cols) | y_row (np cols)]
  let mut c_rows : Array[Array[Int64]] = []
  let mut y_rows : Array[Array[Int64]] = []

  for p = 0; p < np; p = p + 1 {
    let crow = Array::makei(nt, fn(t) {
      (net.post[t][p] - net.pre[t][p]).to_int64()
    })
    let yrow = Array::makei(np, fn(q) { if q == p { 1L } else { 0L } })
    c_rows.push(crow)
    y_rows.push(yrow)
  }

  for t = 0; t < nt; t = t + 1 {
    let next_c : Array[Array[Int64]] = []
    let next_y : Array[Array[Int64]] = []
    let pos_idx : Array[Int] = []
    let neg_idx : Array[Int] = []

    for r = 0; r < c_rows.length(); r = r + 1 {
      let v = c_rows[r][t]
      if v == 0L {
        next_c.push(c_rows[r])
        next_y.push(y_rows[r])
      } else if v > 0L {
        pos_idx.push(r)
      } else {
        neg_idx.push(r)
      }
    }

    for ip = 0; ip < pos_idx.length(); ip = ip + 1 {
      let rp = pos_idx[ip]
      let vp = c_rows[rp][t]
      for jn = 0; jn < neg_idx.length(); jn = jn + 1 {
        let rn = neg_idx[jn]
        let vn = -c_rows[rn][t]
        let g = gcd_i64(vp, vn)
        let mp = vn / g
        let mn = vp / g

        let nc = Array::makei(nt, fn(k) {
          c_rows[rp][k] * mp + c_rows[rn][k] * mn
        })
        let ny = Array::makei(np, fn(k) {
          y_rows[rp][k] * mp + y_rows[rn][k] * mn
        })

        // Normalize by GCD across both nc and ny
        let mut row_g = 0L
        for k = 0; k < nt; k = k + 1 {
          if nc[k] != 0L {
            row_g = if row_g == 0L { nc[k].abs() } else { gcd_i64(row_g, nc[k]) }
          }
        }
        for k = 0; k < np; k = k + 1 {
          if ny[k] != 0L {
            row_g = if row_g == 0L { ny[k].abs() } else { gcd_i64(row_g, ny[k]) }
          }
        }
        if row_g > 1L {
          for k = 0; k < nt; k = k + 1 { nc[k] = nc[k] / row_g }
          for k = 0; k < np; k = k + 1 { ny[k] = ny[k] / row_g }
        }

        // Skip zero y-rows
        let mut non_zero = false
        for k = 0; k < np; k = k + 1 {
          if ny[k] != 0L {
            non_zero = true
            break
          }
        }
        if non_zero {
          next_c.push(nc)
          next_y.push(ny)
        }
      }
    }

    // Filter non-minimal invariants on y_rows to prevent combinatorial blowup
    let min_c : Array[Array[Int64]] = []
    let min_y : Array[Array[Int64]] = []
    for i = 0; i < next_y.length(); i = i + 1 {
      let mut dominated = false
      for j = 0; j < next_y.length(); j = j + 1 {
        if i == j { continue }
        if is_support_superset(next_y[i], next_y[j]) {
          if !is_support_superset(next_y[j], next_y[i]) || j < i {
            dominated = true
            break
          }
        }
      }
      if !dominated {
        min_c.push(next_c[i])
        min_y.push(next_y[i])
      }
    }

    c_rows = min_c
    y_rows = min_y
  }

  // Verify all remaining rows satisfy y^T * C == 0
  for r = 0; r < y_rows.length(); r = r + 1 {
    let y = y_rows[r]
    for t = 0; t < nt; t = t + 1 {
      let mut dot = 0L
      for p = 0; p < np; p = p + 1 {
        dot = dot + y[p] * (net.post[t][p] - net.pre[t][p]).to_int64()
      }
      if dot != 0L {
        panic()
      }
    }
  }

  y_rows
}

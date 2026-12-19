// Hilbert Function, Zero-Dimensional Quotient Ring Basis & Companion Multiplication Matrix

pub struct QuotientInvariants {
  is_zero_dim : Bool
  std_monomial_count : Int
  hilbert_by_deg : Array[Int]
  trace_m0 : Int
  trace_m0_sq : Int
}

/// Check if an ideal is zero-dimensional: for every variable x_v, there exists
/// a basis polynomial whose leading monomial is a pure power x_v^{k_v}.
pub fn is_zero_dimensional(ring : PolyRing, gb : Array[Poly]) -> Bool {
  for v = 0; v < ring.nvars; v = v + 1 {
    let mut found = false
    for i = 0; i < gb.length(); i = i + 1 {
      let lm = gb[i].lm()
      if lm.mask == (1U << v) && lm.exps[v] > 0 {
        found = true
        break
      }
    }
    if !found {
      return false
    }
  }
  true
}

fn is_in_lt_ideal(m : Monomial, lms : Array[Monomial]) -> Bool {
  for i = 0; i < lms.length(); i = i + 1 {
    if lms[i].divides(m) {
      return true
    }
  }
  false
}

/// Enumerate standard monomials not in LT(I) up to max_deg using BFS (@deque.Deque + @hashmap.HashMap)
/// and, when zero-dimensional, compute the companion multiplication matrix M_{x_0} on R/I
/// along with Tr(M_{x_0}) and Tr(M_{x_0}^2) mod p.
pub fn compute_quotient_invariants(
  ring : PolyRing,
  gb : Array[Poly],
  max_deg : Int,
) -> QuotientInvariants {
  let lms : Array[Monomial] = Array(capacity=gb.length())
  for i = 0; i < gb.length(); i = i + 1 {
    lms.push(gb[i].lm())
  }
  let zero_dim = is_zero_dimensional(ring, gb)

  let visited : @hashmap.HashMap[Monomial, Int] = @hashmap.HashMap([], capacity=64)
  let q : @deque.Deque[Monomial] = @deque.Deque([], capacity=64)
  let std_monos : Array[Monomial] = Array(capacity=64)
  let hilbert = Array::make(max_deg + 1, 0)

  let one = Monomial::one(ring.nvars)
  if !is_in_lt_ideal(one, lms) {
    visited.set(one, 0)
    q.push_back(one)
  }

  let deg_cap = if zero_dim { 64 } else { max_deg }
  while !q.is_empty() {
    let cur = q.pop_front().unwrap()
    let idx = std_monos.length()
    visited.set(cur, idx)
    std_monos.push(cur)
    if cur.deg <= max_deg {
      hilbert[cur.deg] = hilbert[cur.deg] + 1
    }
    if cur.deg < deg_cap {
      for v = 0; v < ring.nvars; v = v + 1 {
        let nxt = cur.mul_var(v)
        if !visited.contains(nxt) && !is_in_lt_ideal(nxt, lms) {
          visited.set(nxt, -1)
          q.push_back(nxt)
        }
      }
    }
  }

  // For zero-dimensional ideals with manageable quotient dimension, construct M_{x_0}
  // where column j is NF(x_0 * b_j, G) expressed in the standard monomial basis {b_0, ..., b_{D-1}}.
  let mut tr1 = 0
  let mut tr2 = 0
  let d = std_monos.length()
  if zero_dim && d > 0 && d <= 64 {
    let mat = Array::make(d * d, 0)
    for j = 0; j < d; j = j + 1 {
      let prod_m = std_monos[j].mul_var(0)
      let p_poly : Poly = { terms: [{ coeff: 1, mono: prod_m }], sugar: prod_m.deg }
      let (nf, _) = poly_normal_form(ring, p_poly, gb, -1)
      for t = 0; t < nf.terms.length(); t = t + 1 {
        let term = nf.terms[t]
        match visited.get(term.mono) {
          Some(row) => {
            if row >= 0 && row < d {
              mat[row * d + j] = ring.add(mat[row * d + j], term.coeff)
            }
          }
          None => ()
        }
      }
    }
    // Tr(M) = sum_i M[i, i]; Tr(M^2) = sum_{i, k} M[i, k] * M[k, i]
    for i = 0; i < d; i = i + 1 {
      tr1 = ring.add(tr1, mat[i * d + i])
      for k = 0; k < d; k = k + 1 {
        tr2 = ring.add(tr2, ring.mul(mat[i * d + k], mat[k * d + i]))
      }
    }
  }

  {
    is_zero_dim: zero_dim,
    std_monomial_count: d,
    hilbert_by_deg: hilbert,
    trace_m0: tr1,
    trace_m0_sq: tr2,
  }
}

// Sparse Multivariate Polynomial Arithmetic, S-Polynomials & Normal Form Reduction over GF(p)

pub struct Term {
  coeff : Int
  mono : Monomial
}

pub struct Poly {
  terms : Array[Term] // Strictly sorted in descending order by ring.cmp_mono
  sugar : Int         // Giovini-Mora-Niesi-Robbiano-Traverso sugar degree
}

pub fn Poly::zero() -> Poly {
  { terms: [], sugar: 0 }
}

pub fn Poly::is_zero(self : Poly) -> Bool {
  self.terms.length() == 0
}

pub fn Poly::lm(self : Poly) -> Monomial {
  self.terms[0].mono
}

pub fn Poly::lc(self : Poly) -> Int {
  self.terms[0].coeff
}

pub fn Poly::deg(self : Poly) -> Int {
  let mut d = 0
  for i = 0; i < self.terms.length(); i = i + 1 {
    if self.terms[i].mono.deg > d {
      d = self.terms[i].mono.deg
    }
  }
  d
}

pub fn Poly::constant(ring : PolyRing, c : Int) -> Poly {
  let cn = ring.norm(c)
  if cn == 0 {
    Poly::zero()
  } else {
    { terms: [{ coeff: cn, mono: Monomial::one(ring.nvars) }], sugar: 0 }
  }
}

pub fn Poly::variable(ring : PolyRing, idx : Int) -> Poly {
  { terms: [{ coeff: 1, mono: Monomial::single_var(ring.nvars, idx, 1) }], sugar: 1 }
}

/// Sort raw terms descending and combine like monomials mod p
pub fn Poly::from_terms(ring : PolyRing, raw : Array[Term]) -> Poly {
  let n = raw.length()
  if n == 0 {
    return Poly::zero()
  }
  // Copy & insertion/merge sort descending by ring.cmp_mono
  let arr : Array[Term] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    let c = ring.norm(raw[i].coeff)
    if c != 0 {
      arr.push({ coeff: c, mono: raw[i].mono })
    }
  }
  if arr.length() == 0 {
    return Poly::zero()
  }
  sort_terms_desc(ring, arr, 0, arr.length() - 1)
  let merged : Array[Term] = Array(capacity=arr.length())
  let mut cur_m = arr[0].mono
  let mut cur_c = arr[0].coeff
  let mut max_deg = cur_m.deg
  for i = 1; i < arr.length(); i = i + 1 {
    let t = arr[i]
    if t.mono == cur_m {
      cur_c = ring.add(cur_c, t.coeff)
    } else {
      if cur_c != 0 {
        merged.push({ coeff: cur_c, mono: cur_m })
        if cur_m.deg > max_deg {
          max_deg = cur_m.deg
        }
      }
      cur_m = t.mono
      cur_c = t.coeff
    }
  }
  if cur_c != 0 {
    merged.push({ coeff: cur_c, mono: cur_m })
    if cur_m.deg > max_deg {
      max_deg = cur_m.deg
    }
  }
  { terms: merged, sugar: max_deg }
}

fn sort_terms_desc(ring : PolyRing, arr : Array[Term], lo : Int, hi : Int) -> Unit {
  if lo >= hi {
    return
  }
  if hi - lo <= 16 {
    for i = lo + 1; i <= hi; i = i + 1 {
      let key = arr[i]
      let mut j = i - 1
      while j >= lo && ring.cmp_mono(arr[j].mono, key.mono) < 0 {
        arr[j + 1] = arr[j]
        j = j - 1
      }
      arr[j + 1] = key
    }
    return
  }
  let mid = lo + (hi - lo) / 2
  let pivot = arr[mid].mono
  let mut i = lo
  let mut j = hi
  while i <= j {
    while ring.cmp_mono(arr[i].mono, pivot) > 0 {
      i = i + 1
    }
    while ring.cmp_mono(arr[j].mono, pivot) < 0 {
      j = j - 1
    }
    if i <= j {
      let tmp = arr[i]
      arr[i] = arr[j]
      arr[j] = tmp
      i = i + 1
      j = j - 1
    }
  }
  if lo < j {
    sort_terms_desc(ring, arr, lo, j)
  }
  if i < hi {
    sort_terms_desc(ring, arr, i, hi)
  }
}

pub fn Poly::make_monic(self : Poly, ring : PolyRing) -> Poly {
  if self.is_zero() {
    return self
  }
  let lc = self.lc()
  if lc == 1 {
    return self
  }
  let inv_lc = ring.inv(lc)
  let out : Array[Term] = Array(capacity=self.terms.length())
  for i = 0; i < self.terms.length(); i = i + 1 {
    let t = self.terms[i]
    out.push({ coeff: ring.mul(t.coeff, inv_lc), mono: t.mono })
  }
  { terms: out, sugar: self.sugar }
}

/// Linear merge: f + scale * m * g (mod p), tracking sugar degree
pub fn poly_add_scaled_mul(
  ring : PolyRing,
  f : Poly,
  scale : Int,
  m : Monomial,
  g : Poly,
) -> Poly {
  if scale == 0 || g.is_zero() {
    return f
  }
  let nf = f.terms.length()
  let ng = g.terms.length()
  let out : Array[Term] = Array(capacity=nf + ng)
  let mut i = 0
  let mut j = 0
  while i < nf && j < ng {
    let tf = f.terms[i]
    let tg = g.terms[j]
    let gm = tg.mono.mul(m)
    let cmp = ring.cmp_mono(tf.mono, gm)
    if cmp > 0 {
      out.push(tf)
      i = i + 1
    } else if cmp < 0 {
      let c = ring.mul(scale, tg.coeff)
      if c != 0 {
        out.push({ coeff: c, mono: gm })
      }
      j = j + 1
    } else {
      let c = ring.add(tf.coeff, ring.mul(scale, tg.coeff))
      if c != 0 {
        out.push({ coeff: c, mono: tf.mono })
      }
      i = i + 1
      j = j + 1
    }
  }
  while i < nf {
    out.push(f.terms[i])
    i = i + 1
  }
  while j < ng {
    let tg = g.terms[j]
    let c = ring.mul(scale, tg.coeff)
    if c != 0 {
      out.push({ coeff: c, mono: tg.mono.mul(m) })
    }
    j = j + 1
  }
  let sg = g.sugar + m.deg
  let new_sugar = if f.sugar >= sg { f.sugar } else { sg }
  { terms: out, sugar: new_sugar }
}

pub fn Poly::add(self : Poly, ring : PolyRing, other : Poly) -> Poly {
  poly_add_scaled_mul(ring, self, 1, Monomial::one(ring.nvars), other)
}

pub fn Poly::sub(self : Poly, ring : PolyRing, other : Poly) -> Poly {
  poly_add_scaled_mul(ring, self, ring.p - 1, Monomial::one(ring.nvars), other)
}

pub fn Poly::scale(self : Poly, ring : PolyRing, c : Int) -> Poly {
  let cn = ring.norm(c)
  if cn == 0 || self.is_zero() {
    return Poly::zero()
  }
  let out : Array[Term] = Array(capacity=self.terms.length())
  for i = 0; i < self.terms.length(); i = i + 1 {
    let t = self.terms[i]
    out.push({ coeff: ring.mul(t.coeff, cn), mono: t.mono })
  }
  { terms: out, sugar: self.sugar }
}

pub fn Poly::mul_term(self : Poly, ring : PolyRing, coeff : Int, mono : Monomial) -> Poly {
  let cn = ring.norm(coeff)
  if cn == 0 || self.is_zero() {
    return Poly::zero()
  }
  let out : Array[Term] = Array(capacity=self.terms.length())
  for i = 0; i < self.terms.length(); i = i + 1 {
    let t = self.terms[i]
    out.push({ coeff: ring.mul(t.coeff, cn), mono: t.mono.mul(mono) })
  }
  { terms: out, sugar: self.sugar + mono.deg }
}

pub fn Poly::mul(self : Poly, ring : PolyRing, other : Poly) -> Poly {
  if self.is_zero() || other.is_zero() {
    return Poly::zero()
  }
  let mut acc = Poly::zero()
  for i = 0; i < self.terms.length(); i = i + 1 {
    let t = self.terms[i]
    acc = poly_add_scaled_mul(ring, acc, t.coeff, t.mono, other)
  }
  acc
}

/// Exact S-polynomial of two monic (or non-monic) polynomials with sugar degree
pub fn poly_spoly(ring : PolyRing, f : Poly, g : Poly) -> Poly {
  let lmf = f.lm()
  let lmg = g.lm()
  let l = lmf.lcm(lmg)
  let mf = l.div_exact(lmf)
  let mg = l.div_exact(lmg)
  // Scale by inverses of leading coefficients so leading terms cancel exactly
  let sf = ring.inv(f.lc())
  let sg = ring.neg(ring.inv(g.lc()))
  let f_part = f.mul_term(ring, sf, mf)
  poly_add_scaled_mul(ring, f_part, sg, mg, g)
}

/// Multivariate Normal Form / Division Algorithm modulo a basis of monic polynomials.
/// Returns (remainder, reduction_steps) as a multi-value tuple!
pub fn poly_normal_form(
  ring : PolyRing,
  poly : Poly,
  basis : Array[Poly],
  skip_idx : Int,
) -> (Poly, Int) {
  let mut cur = poly
  let rem_terms : Array[Term] = Array(capacity=16)
  let mut steps = 0
  let nb = basis.length()

  while !cur.is_zero() {
    let lead = cur.terms[0]
    let mut best_idx = -1
    let mut best_len = 2147483647
    // Pick shortest divisor whose LM divides lead.mono (reduces intermediate swell!)
    for i = 0; i < nb; i = i + 1 {
      if i == skip_idx {
        continue
      }
      let g = basis[i]
      if !g.is_zero() && g.lm().divides(lead.mono) {
        let gl = g.terms.length()
        if gl < best_len {
          best_len = gl
          best_idx = i
        }
      }
    }
    if best_idx >= 0 {
      let g = basis[best_idx]
      let q_mono = lead.mono.div_exact(g.lm())
      let q_coeff = ring.neg(ring.div(lead.coeff, g.lc()))
      cur = poly_add_scaled_mul(ring, cur, q_coeff, q_mono, g)
      steps = steps + 1
    } else {
      // Leading term is irreducible: move to remainder tail and strip from cur
      rem_terms.push(lead)
      let rest : Array[Term] = Array(capacity=cur.terms.length() - 1)
      for k = 1; k < cur.terms.length(); k = k + 1 {
        rest.push(cur.terms[k])
      }
      cur = { terms: rest, sugar: cur.sugar }
    }
  }
  ({ terms: rem_terms, sugar: cur.sugar }, steps)
}

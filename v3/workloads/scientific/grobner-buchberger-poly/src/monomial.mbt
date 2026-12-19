// Multivariate Monomial Representation & GrevLex / GrLex / Lex Orderings

pub struct Monomial {
  exps : FixedArray[Int]
  deg : Int
  mask : UInt
  hash_val : Int
}

fn compute_mono_meta(exps : FixedArray[Int]) -> (Int, UInt, Int) {
  let mut deg = 0
  let mut mask = 0U
  let mut h = 2166136261U
  for i = 0; i < exps.length(); i = i + 1 {
    let e = exps[i]
    deg = deg + e
    if e > 0 {
      mask = mask | (1U << i)
    }
    h = (h ^ e.reinterpret_as_uint()) * 16777619U
  }
  (deg, mask, h.reinterpret_as_int())
}

pub fn Monomial::from_array(arr : Array[Int]) -> Monomial {
  let n = arr.length()
  let exps = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    exps[i] = arr[i]
  }
  let (deg, mask, hash_val) = compute_mono_meta(exps)
  { exps, deg, mask, hash_val }
}

pub fn Monomial::from_fixed(exps : FixedArray[Int]) -> Monomial {
  let (deg, mask, hash_val) = compute_mono_meta(exps)
  { exps, deg, mask, hash_val }
}

pub fn Monomial::one(nvars : Int) -> Monomial {
  let exps = FixedArray::make(nvars, 0)
  { exps, deg: 0, mask: 0U, hash_val: 0 }
}

pub fn Monomial::single_var(nvars : Int, idx : Int, pow : Int) -> Monomial {
  let exps = FixedArray::make(nvars, 0)
  exps[idx] = pow
  let (deg, mask, hash_val) = compute_mono_meta(exps)
  { exps, deg, mask, hash_val }
}

pub impl Eq for Monomial with equal(self, other) -> Bool {
  if self.deg != other.deg || self.mask != other.mask || self.hash_val != other.hash_val {
    return false
  }
  let n = self.exps.length()
  if n != other.exps.length() {
    return false
  }
  for i = 0; i < n; i = i + 1 {
    if self.exps[i] != other.exps[i] {
      return false
    }
  }
  true
}

pub impl Hash for Monomial with hash_combine(self, hasher) {
  hasher.combine_int(self.hash_val)
  hasher.combine_int(self.deg)
  for i = 0; i < self.exps.length(); i = i + 1 {
    hasher.combine_int(self.exps[i])
  }
}

/// Graded Reverse Lexicographic order (GrevLex):
/// Compare total degree first; on ties, the LARGER monomial has a SMALLER exponent
/// in the LAST variable where they differ!
pub fn monomial_cmp_grevlex(a : Monomial, b : Monomial) -> Int {
  if a.deg != b.deg {
    return if a.deg > b.deg { 1 } else { -1 }
  }
  let mut i = a.exps.length() - 1
  while i >= 0 {
    let ea = a.exps[i]
    let eb = b.exps[i]
    if ea != eb {
      return if ea < eb { 1 } else { -1 }
    }
    i = i - 1
  }
  0
}

/// Graded Lexicographic order (GrLex)
pub fn monomial_cmp_grlex(a : Monomial, b : Monomial) -> Int {
  if a.deg != b.deg {
    return if a.deg > b.deg { 1 } else { -1 }
  }
  monomial_cmp_lex(a, b)
}

/// Pure Lexicographic order (Lex): x_0 > x_1 > ... > x_{n-1}
pub fn monomial_cmp_lex(a : Monomial, b : Monomial) -> Int {
  let n = a.exps.length()
  for i = 0; i < n; i = i + 1 {
    let ea = a.exps[i]
    let eb = b.exps[i]
    if ea != eb {
      return if ea > eb { 1 } else { -1 }
    }
  }
  0
}

/// Fast divisibility check: does `self` divide `other`?
pub fn Monomial::divides(self : Monomial, other : Monomial) -> Bool {
  if self.deg > other.deg {
    return false
  }
  if (self.mask & other.mask) != self.mask {
    return false
  }
  let n = self.exps.length()
  for i = 0; i < n; i = i + 1 {
    if self.exps[i] > other.exps[i] {
      return false
    }
  }
  true
}

/// Buchberger's First Criterion (Product Criterion): gcd(a, b) == 1
pub fn Monomial::is_coprime(self : Monomial, other : Monomial) -> Bool {
  (self.mask & other.mask) == 0U
}

pub fn Monomial::mul(self : Monomial, other : Monomial) -> Monomial {
  let n = self.exps.length()
  let exps = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    exps[i] = self.exps[i] + other.exps[i]
  }
  Monomial::from_fixed(exps)
}

/// Exact division `self / other`, assuming `other.divides(self)`
pub fn Monomial::div_exact(self : Monomial, other : Monomial) -> Monomial {
  let n = self.exps.length()
  let exps = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    exps[i] = self.exps[i] - other.exps[i]
  }
  Monomial::from_fixed(exps)
}

/// Least common multiple of two monomials
pub fn Monomial::lcm(self : Monomial, other : Monomial) -> Monomial {
  let n = self.exps.length()
  let exps = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let ea = self.exps[i]
    let eb = other.exps[i]
    exps[i] = if ea >= eb { ea } else { eb }
  }
  Monomial::from_fixed(exps)
}

/// Multiply by single variable x_idx
pub fn Monomial::mul_var(self : Monomial, idx : Int) -> Monomial {
  let n = self.exps.length()
  let exps = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    exps[i] = self.exps[i]
  }
  exps[idx] = exps[idx] + 1
  Monomial::from_fixed(exps)
}

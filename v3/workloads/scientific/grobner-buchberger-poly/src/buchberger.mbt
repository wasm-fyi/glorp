// Buchberger's Algorithm with Gebauer-Moller (1988) Critical Pair Criteria,
// Sugar Selection Strategy, Full Interreduction, and Criterion Self-Verifier.

pub struct CritPair {
  i : Int
  j : Int
  lcm : Monomial
  sugar : Int
}

pub impl Eq for CritPair with equal(self, other) -> Bool {
  self.i == other.i && self.j == other.j
}

/// Min-heap comparator for @priority_queue.PriorityQueue (which is a max-heap):
/// Prefer smaller sugar degree, then smaller LCM total degree, then smaller GrevLex LCM.
pub impl Compare for CritPair with compare(self, other) -> Int {
  if self.sugar < other.sugar {
    return 1
  } else if self.sugar > other.sugar {
    return -1
  }
  if self.lcm.deg < other.lcm.deg {
    return 1
  } else if self.lcm.deg > other.lcm.deg {
    return -1
  }
  let c = monomial_cmp_grevlex(self.lcm, other.lcm)
  if c < 0 {
    return 1
  } else if c > 0 {
    return -1
  }
  if self.j < other.j {
    1
  } else if self.j > other.j {
    -1
  } else if self.i < other.i {
    1
  } else if self.i > other.i {
    -1
  } else {
    0
  }
}

pub struct BuchbergerStats {
  mut pairs_considered : Int
  mut pruned_product : Int
  mut pruned_chain_old : Int
  mut pruned_chain_new : Int
  mut zero_reductions : Int
  mut nonzero_reductions : Int
  mut total_div_steps : Int
}

pub fn BuchbergerStats::new() -> BuchbergerStats {
  {
    pairs_considered: 0,
    pruned_product: 0,
    pruned_chain_old: 0,
    pruned_chain_new: 0,
    zero_reductions: 0,
    nonzero_reductions: 0,
    total_div_steps: 0,
  }
}

/// Gebauer-Moller UPDATE(G, B, h):
/// Given current basis G, live pair set (indexed by active_pairs), and new generator h
/// (already appended at index t = G.length() - 1):
///   1. Apply B-criterion to discard obsolete old pairs in active_pairs
///   2. Apply M-criterion & F-criterion to filter new pairs (i, t)
///   3. Discard disjoint-LM pairs via Buchberger's Product Criterion
///   4. Push surviving pairs into the sugar priority queue
fn gebauer_moller_update(
  basis : Array[Poly],
  active_pairs : Array[CritPair],
  pq : @priority_queue.PriorityQueue[CritPair],
  t : Int,
  stats : BuchbergerStats,
) -> Unit {
  let h = basis[t]
  let lm_h = h.lm()

  // Step 1: Build candidate new pairs C = { (i, t) : 0 <= i < t }
  let c_lcm : Array[Monomial] = Array(capacity=t)
  let c_coprime : Array[Bool] = Array(capacity=t)
  for i = 0; i < t; i = i + 1 {
    let lm_i = basis[i].lm()
    c_lcm.push(lm_i.lcm(lm_h))
    c_coprime.push(lm_i.is_coprime(lm_h))
  }

  // Step 2: B-criterion on existing active pairs (i, j)
  let kept_old : Array[CritPair] = Array(capacity=active_pairs.length())
  for k = 0; k < active_pairs.length(); k = k + 1 {
    let pair = active_pairs[k]
    let l_ij = pair.lcm
    if lm_h.divides(l_ij) && c_lcm[pair.i] != l_ij && c_lcm[pair.j] != l_ij {
      stats.pruned_chain_old = stats.pruned_chain_old + 1
    } else {
      kept_old.push(pair)
    }
  }
  active_pairs.clear()
  for k = 0; k < kept_old.length(); k = k + 1 {
    active_pairs.push(kept_old[k])
  }

  // Step 3: M-criterion & F-criterion on new pairs (i, t)
  // Keep pair i unless there exists k != i with:
  //   c_lcm[k] strictly divides c_lcm[i], OR (c_lcm[k] == c_lcm[i] && k < i)
  let alive = Array::make(t, true)
  for i = 0; i < t; i = i + 1 {
    if !alive[i] {
      continue
    }
    let li = c_lcm[i]
    for k = 0; k < t; k = k + 1 {
      if k == i || !alive[k] {
        continue
      }
      let lk = c_lcm[k]
      if lk.divides(li) {
        if lk != li || k < i {
          alive[i] = false
          stats.pruned_chain_new = stats.pruned_chain_new + 1
          break
        }
      }
    }
  }

  // Step 4: Filter out coprime pairs (Product Criterion) and enqueue survivors
  for i = 0; i < t; i = i + 1 {
    if !alive[i] {
      continue
    }
    if c_coprime[i] {
      stats.pruned_product = stats.pruned_product + 1
      continue
    }
    let l = c_lcm[i]
    let gi = basis[i]
    let s1 = gi.sugar + (l.deg - gi.lm().deg)
    let s2 = h.sugar + (l.deg - lm_h.deg)
    let sugar = if s1 >= s2 { s1 } else { s2 }
    let cp : CritPair = { i, j: t, lcm: l, sugar }
    active_pairs.push(cp)
    pq.push(cp)
    stats.pairs_considered = stats.pairs_considered + 1
  }
}

/// Remove a popped pair from active_pairs; returns true if pair was still alive (not B-pruned)
fn consume_if_active(active_pairs : Array[CritPair], pair : CritPair) -> Bool {
  let n = active_pairs.length()
  for k = 0; k < n; k = k + 1 {
    let p = active_pairs[k]
    if p.i == pair.i && p.j == pair.j {
      // Swap-remove O(1)
      let last = active_pairs.pop().unwrap()
      if k < active_pairs.length() {
        active_pairs[k] = last
      }
      return true
    }
  }
  false
}

/// Full minimal interreduction -> unique canonical reduced Groebner basis
pub fn reduce_groebner_basis(ring : PolyRing, raw : Array[Poly]) -> Array[Poly] {
  // 1. Filter out zero polynomials and redundant generators whose LM is divisible by another
  let n = raw.length()
  let keep = Array::make(n, true)
  for i = 0; i < n; i = i + 1 {
    if raw[i].is_zero() {
      keep[i] = false
      continue
    }
    let lmi = raw[i].lm()
    for j = 0; j < n; j = j + 1 {
      if i == j || !keep[j] || raw[j].is_zero() {
        continue
      }
      let lmj = raw[j].lm()
      if lmj.divides(lmi) {
        if lmj != lmi || j < i {
          keep[i] = false
          break
        }
      }
    }
  }

  let minimal : Array[Poly] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    if keep[i] {
      minimal.push(raw[i].make_monic(ring))
    }
  }

  // 2. Tail-reduce every generator modulo the rest of the basis
  let m = minimal.length()
  for i = 0; i < m; i = i + 1 {
    let (red, _) = poly_normal_form(ring, minimal[i], minimal, i)
    minimal[i] = red.make_monic(ring)
  }

  // 3. Canonical ascending sort by leading monomial
  for i = 1; i < m; i = i + 1 {
    let key = minimal[i]
    let mut j = i - 1
    while j >= 0 && ring.cmp_mono(minimal[j].lm(), key.lm()) > 0 {
      minimal[j + 1] = minimal[j]
      j = j - 1
    }
    minimal[j + 1] = key
  }
  minimal
}

/// Compute the unique reduced Groebner basis of ideal <gens> over GF(p).
/// Multi-value return: (reduced_basis, stats)
pub fn buchberger_groebner(
  ring : PolyRing,
  gens : Array[Poly],
) -> (Array[Poly], BuchbergerStats) {
  let stats = BuchbergerStats::new()
  let basis : Array[Poly] = Array(capacity=gens.length() * 4)
  let active_pairs : Array[CritPair] = Array(capacity=64)
  let pq : @priority_queue.PriorityQueue[CritPair] = @priority_queue.PriorityQueue::from_array([])

  // Pre-sort initial generators by ascending leading monomial for faster convergence
  let sorted_gens : Array[Poly] = Array(capacity=gens.length())
  for i = 0; i < gens.length(); i = i + 1 {
    if !gens[i].is_zero() {
      sorted_gens.push(gens[i].make_monic(ring))
    }
  }
  for i = 1; i < sorted_gens.length(); i = i + 1 {
    let key = sorted_gens[i]
    let mut j = i - 1
    while j >= 0 && ring.cmp_mono(sorted_gens[j].lm(), key.lm()) > 0 {
      sorted_gens[j + 1] = sorted_gens[j]
      j = j - 1
    }
    sorted_gens[j + 1] = key
  }

  // Insert initial generators with incremental inter-reduction & Gebauer-Moller update
  for k = 0; k < sorted_gens.length(); k = k + 1 {
    let (rem, steps) = poly_normal_form(ring, sorted_gens[k], basis, -1)
    stats.total_div_steps = stats.total_div_steps + steps
    if !rem.is_zero() {
      let h = rem.make_monic(ring)
      let t = basis.length()
      basis.push(h)
      if h.lm().deg == 0 {
        // Unit ideal <1> detected early!
        return ([Poly::constant(ring, 1)], stats)
      }
      gebauer_moller_update(basis, active_pairs, pq, t, stats)
    }
  }

  // Main Buchberger critical-pair completion loop
  while !pq.is_empty() {
    let pair = pq.pop().unwrap()
    if !consume_if_active(active_pairs, pair) {
      continue
    }
    let sp = poly_spoly(ring, basis[pair.i], basis[pair.j])
    if sp.is_zero() {
      stats.zero_reductions = stats.zero_reductions + 1
      continue
    }
    let (rem, steps) = poly_normal_form(ring, sp, basis, -1)
    stats.total_div_steps = stats.total_div_steps + steps
    if rem.is_zero() {
      stats.zero_reductions = stats.zero_reductions + 1
    } else {
      stats.nonzero_reductions = stats.nonzero_reductions + 1
      let h = rem.make_monic(ring)
      if h.lm().deg == 0 {
        return ([Poly::constant(ring, 1)], stats)
      }
      let t = basis.length()
      basis.push(h)
      gebauer_moller_update(basis, active_pairs, pq, t, stats)
    }
  }

  let reduced = reduce_groebner_basis(ring, basis)
  (reduced, stats)
}

/// Independent Buchberger Criterion & Canonical Reduced-Basis Verifier:
///   1. Every original generator reduces to 0 mod G
///   2. Every non-coprime S-polynomial S(g_i, g_j) reduces to 0 mod G
///   3. Every g_i is monic and no LM(g_i) divides any term of g_j (i != j)
/// Returns 0 on success, or non-zero error code on failure.
pub fn verify_reduced_groebner(
  ring : PolyRing,
  orig_gens : Array[Poly],
  gb : Array[Poly],
) -> Int {
  // Check 1: ideal inclusion I(orig_gens) <= I(gb)
  for k = 0; k < orig_gens.length(); k = k + 1 {
    let (rem, _) = poly_normal_form(ring, orig_gens[k], gb, -1)
    if !rem.is_zero() {
      return 1
    }
  }
  // Check 2: minimality, monicity, and full interreduction
  let m = gb.length()
  for i = 0; i < m; i = i + 1 {
    if gb[i].is_zero() || gb[i].lc() != 1 {
      return 2
    }
    let lmi = gb[i].lm()
    for j = 0; j < m; j = j + 1 {
      if i == j {
        continue
      }
      let gj = gb[j]
      for t = 0; t < gj.terms.length(); t = t + 1 {
        if lmi.divides(gj.terms[t].mono) {
          return 3
        }
      }
    }
  }
  // Check 3: Buchberger's Criterion on all pairs (i < j)
  for i = 0; i < m; i = i + 1 {
    for j = i + 1; j < m; j = j + 1 {
      if gb[i].lm().is_coprime(gb[j].lm()) {
        continue
      }
      let sp = poly_spoly(ring, gb[i], gb[j])
      let (rem, _) = poly_normal_form(ring, sp, gb, -1)
      if !rem.is_zero() {
        return 4
      }
    }
  }
  0
}

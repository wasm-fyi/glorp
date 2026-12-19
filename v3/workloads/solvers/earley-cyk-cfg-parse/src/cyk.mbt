// ============================================================================
// Weighted CYK Solver (Inside Probability Sum + Viterbi Max Tree)
// ============================================================================

///|
pub struct CykResult {
  recognized : Bool
  total_inside : Double
  viterbi_prob : Double
  active_cells : Int
}

///|
/// Weighted CYK over CNF grammar with unit-chain closure.
pub fn parse_cyk(cnf : CnfGrammar, tokens : Array[Int]) -> CykResult {
  let n = tokens.length()
  let nt = cnf.num_nt
  if n == 0 {
    return { recognized: false, total_inside: 0.0, viterbi_prob: 0.0, active_cells: 0 }
  }

  // Table indexed by ((i * n + j) * nt + a) for span [i, j] (0 <= i <= j < n)
  let total_slots = n * n * nt
  let inside = Array::make(total_slots, 0.0)
  let vit = Array::make(total_slots, 0.0)
  let mut active_cells = 0

  let propagate_chains = fn(base : Int) -> Unit {
    if cnf.chain_rules.is_empty() {
      return
    }
    // Relax unit chain rules A -> B (acyclic / small fixed iterations)
    for _pass = 0; _pass < 4; _pass = _pass + 1 {
      let mut any = false
      for ci = 0; ci < cnf.chain_rules.length(); ci = ci + 1 {
        let (a, b, p) = cnf.chain_rules[ci]
        let vb = vit[base + b] * p
        if vb > vit[base + a] {
          vit[base + a] = vb
          any = true
        }
        // Only single-pass exact propagation for acyclic chains
        if _pass == 0 {
          inside[base + a] = inside[base + a] + inside[base + b] * p
        }
      }
      if !any && _pass > 0 {
        break
      }
    }
  }

  // Length-1 spans (lexical unary rules)
  for i = 0; i < n; i = i + 1 {
    let tok = tokens[i]
    let base = (i * n + i) * nt
    for ui = 0; ui < cnf.unary_rules.length(); ui = ui + 1 {
      let u = cnf.unary_rules[ui]
      if u.term == tok {
        inside[base + u.lhs] = inside[base + u.lhs] + u.prob
        if u.prob > vit[base + u.lhs] {
          vit[base + u.lhs] = u.prob
        }
      }
    }
    propagate_chains(base)
  }

  // Span length len = 2 .. n
  for len = 2; len <= n; len = len + 1 {
    for i = 0; i <= n - len; i = i + 1 {
      let j = i + len - 1
      let dst = (i * n + j) * nt
      for k = i; k < j; k = k + 1 {
        let left_base = (i * n + k) * nt
        let right_base = ((k + 1) * n + j) * nt
        for bi = 0; bi < cnf.binary_rules.length(); bi = bi + 1 {
          let br = cnf.binary_rules[bi]
          let lin = inside[left_base + br.left]
          let rin = inside[right_base + br.right]
          if lin > 0.0 && rin > 0.0 {
            inside[dst + br.lhs] = inside[dst + br.lhs] + br.prob * lin * rin
            let cv = br.prob * vit[left_base + br.left] * vit[right_base + br.right]
            if cv > vit[dst + br.lhs] {
              vit[dst + br.lhs] = cv
            }
          }
        }
      }
      propagate_chains(dst)
    }
  }

  for s = 0; s < total_slots; s = s + 1 {
    if inside[s] > 0.0 {
      active_cells = active_cells + 1
    }
  }

  let root_off = (0 * n + (n - 1)) * nt + cnf.start_sym
  let total_inside = inside[root_off]
  let viterbi_prob = vit[root_off]
  {
    recognized: total_inside > 0.0,
    total_inside,
    viterbi_prob,
    active_cells,
  }
}

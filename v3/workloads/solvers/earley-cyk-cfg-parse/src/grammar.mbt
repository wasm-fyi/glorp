// ============================================================================
// Probabilistic Context-Free Grammar (PCFG) & CNF Binarization
// ============================================================================

///|
pub enum Sym {
  NT(Int) // Non-terminal ID
  T(Int)  // Terminal token ID
}

///|
pub struct PcfgRule {
  lhs : Int
  rhs : Array[Sym]
  prob : Double
}

///|
pub struct Grammar {
  num_nt : Int
  start_sym : Int
  rules : Array[PcfgRule]
  rules_by_lhs : Array[Array[Int]]
  nullable : Array[Bool]
}

///|
pub fn Grammar::new(
  num_nt : Int,
  start_sym : Int,
  rules : Array[PcfgRule],
) -> Grammar {
  let rules_by_lhs : Array[Array[Int]] = []
  for _i = 0; _i < num_nt; _i = _i + 1 {
    rules_by_lhs.push([])
  }
  for r_id = 0; r_id < rules.length(); r_id = r_id + 1 {
    rules_by_lhs[rules[r_id].lhs].push(r_id)
  }

  // Fixed-point computation of nullable non-terminals
  let nullable = Array::make(num_nt, false)
  let mut changed = true
  while changed {
    changed = false
    for r_id = 0; r_id < rules.length(); r_id = r_id + 1 {
      let r = rules[r_id]
      if nullable[r.lhs] {
        continue
      }
      let mut all_null = true
      for k = 0; k < r.rhs.length(); k = k + 1 {
        match r.rhs[k] {
          T(_) => {
            all_null = false
            break
          }
          NT(nt) =>
            if !nullable[nt] {
              all_null = false
              break
            }
        }
      }
      if all_null {
        nullable[r.lhs] = true
        changed = true
      }
    }
  }

  { num_nt, start_sym, rules, rules_by_lhs, nullable }
}

///|
pub struct CnfBinaryRule {
  lhs : Int
  left : Int
  right : Int
  prob : Double
}

///|
pub struct CnfUnaryRule {
  lhs : Int
  term : Int
  prob : Double
}

///|
pub struct CnfGrammar {
  num_nt : Int
  start_sym : Int
  binary_rules : Array[CnfBinaryRule]
  unary_rules : Array[CnfUnaryRule]
  // Chain closure rules A -> B (from unit productions or nullable elimination)
  chain_rules : Array[(Int, Int, Double)]
}

///|
/// Convert a general epsilon-free / acyclic-unit PCFG into weighted CNF
/// by introducing auxiliary non-terminals for terminals in >1-len rules and
/// binarizing right-hand sides > 2 symbols.
pub fn Grammar::to_cnf(self : Grammar) -> CnfGrammar {
  let mut next_nt = self.num_nt
  let term_nt_map : @hashmap.HashMap[Int, Int] = @hashmap.HashMap::from_array(
    [],
  )
  let binary_rules : Array[CnfBinaryRule] = []
  let unary_rules : Array[CnfUnaryRule] = []
  let chain_rules : Array[(Int, Int, Double)] = []

  let get_term_nt = fn(t : Int) -> Int {
    match term_nt_map.get(t) {
      Some(id) => id
      None => {
        let id = next_nt
        next_nt = next_nt + 1
        term_nt_map[t] = id
        unary_rules.push({ lhs: id, term: t, prob: 1.0 })
        id
      }
    }
  }

  for r_id = 0; r_id < self.rules.length(); r_id = r_id + 1 {
    let r = self.rules[r_id]
    let len = r.rhs.length()
    if len == 0 {
      continue
    } else if len == 1 {
      match r.rhs[0] {
        T(t) => unary_rules.push({ lhs: r.lhs, term: t, prob: r.prob })
        NT(b) => chain_rules.push((r.lhs, b, r.prob))
      }
    } else {
      let syms : Array[Int] = []
      for k = 0; k < len; k = k + 1 {
        match r.rhs[k] {
          NT(nt) => syms.push(nt)
          T(t) => syms.push(get_term_nt(t))
        }
      }
      // Binarize [s0, s1, ..., s_{k-1}] right-associatively:
      // lhs -> s0 aux_1 (prob = r.prob), aux_1 -> s1 aux_2 (1.0), ...
      let mut cur_lhs = r.lhs
      let mut cur_prob = r.prob
      for k = 0; k < syms.length() - 2; k = k + 1 {
        let aux = next_nt
        next_nt = next_nt + 1
        binary_rules.push({
          lhs: cur_lhs,
          left: syms[k],
          right: aux,
          prob: cur_prob,
        })
        cur_lhs = aux
        cur_prob = 1.0
      }
      binary_rules.push({
        lhs: cur_lhs,
        left: syms[syms.length() - 2],
        right: syms[syms.length() - 1],
        prob: cur_prob,
      })
    }
  }

  { num_nt: next_nt, start_sym: self.start_sym, binary_rules, unary_rules, chain_rules }
}

///|
/// Build an ambiguous probabilistic grammar corpus covering:
///   0: Ambiguous Arithmetic / Functional Expression Grammar (left-recursive + precedence ambiguity)
///   1: Ambiguous Natural Language PP-Attachment & Coordination Grammar
///   2: Ambiguous RNA/Bracketed Dyck-like Secondary Structure SCFG
pub fn build_grammar_corpus() -> Array[(Grammar, Array[Array[Int]])] {
  let corpus : Array[(Grammar, Array[Array[Int]])] = []

  // --- Grammar 0: Ambiguous Expression Grammar ---
  // Terminals: 0='id', 1='+', 2='*', 3='(', 4=')', 5='-'
  // Non-terminals: 0=E (start), 1=OpAdd, 2=OpMul
  // E -> E + E (0.28) | E * E (0.22) | ( E ) (0.14) | - E (0.08) | id (0.28)
  // Using E -> E + E gives Catalan-number ambiguity so inside & Viterbi differ sharply!
  let g0_rules : Array[PcfgRule] = [
    { lhs: 0, rhs: [NT(0), T(1), NT(0)], prob: 0.28 }, // E -> E + E
    { lhs: 0, rhs: [NT(0), T(2), NT(0)], prob: 0.22 }, // E -> E * E
    { lhs: 0, rhs: [T(3), NT(0), T(4)], prob: 0.14 },  // E -> ( E )
    { lhs: 0, rhs: [T(5), NT(0)], prob: 0.08 },        // E -> - E
    { lhs: 0, rhs: [T(0)], prob: 0.28 },               // E -> id
  ]
  let g0 = Grammar::new(1, 0, g0_rules)
  let s0 : Array[Array[Int]] = [
    [0, 1, 0, 2, 0],                         // id + id * id
    [0, 1, 0, 2, 0, 1, 0],                   // id + id * id + id
    [3, 0, 1, 0, 4, 2, 5, 0],                // ( id + id ) * - id
    [0, 2, 0, 1, 0, 2, 0, 1, 0],             // id * id + id * id + id
    [3, 0, 1, 0, 2, 0, 4, 1, 3, 0, 2, 0, 4], // ( id + id * id ) + ( id * id )
  ]
  corpus.push((g0, s0))

  // --- Grammar 1: Ambiguous Natural Language PP-Attachment PCFG ---
  // Terminals: 0=Det, 1=N, 2=V, 3=P, 4=Conj
  // Non-terminals: 0=S, 1=NP, 2=VP, 3=PP
  let g1_rules : Array[PcfgRule] = [
    { lhs: 0, rhs: [NT(1), NT(2)], prob: 0.85 },               // S -> NP VP
    { lhs: 0, rhs: [NT(0), T(4), NT(0)], prob: 0.15 },         // S -> S Conj S
    { lhs: 1, rhs: [T(0), T(1)], prob: 0.48 },                 // NP -> Det N
    { lhs: 1, rhs: [T(1)], prob: 0.18 },                       // NP -> N
    { lhs: 1, rhs: [NT(1), NT(3)], prob: 0.24 },               // NP -> NP PP
    { lhs: 1, rhs: [NT(1), T(4), NT(1)], prob: 0.10 },         // NP -> NP Conj NP
    { lhs: 2, rhs: [T(2), NT(1)], prob: 0.52 },                // VP -> V NP
    { lhs: 2, rhs: [NT(2), NT(3)], prob: 0.30 },                // VP -> VP PP
    { lhs: 2, rhs: [T(2)], prob: 0.18 },                       // VP -> V
    { lhs: 3, rhs: [T(3), NT(1)], prob: 1.00 },                // PP -> P NP
  ]
  let g1 = Grammar::new(4, 0, g1_rules)
  let s1 : Array[Array[Int]] = [
    [0, 1, 2, 0, 1, 3, 0, 1],                   // Det N V Det N P Det N (classic PP attach)
    [0, 1, 2, 0, 1, 3, 0, 1, 3, 0, 1],          // two PPs (5 Catalan trees!)
    [0, 1, 3, 1, 2, 0, 1, 4, 0, 1, 3, 0, 1],    // NP PP V NP Conj NP PP
    [1, 2, 0, 1, 3, 1, 4, 0, 1, 2, 1],          // S Conj S
  ]
  corpus.push((g1, s1))

  // --- Grammar 2: Ambiguous Dyck / RNA Hairpin-Stem SCFG ---
  // Terminals: 0='A', 1='U', 2='G', 3='C', 4='.'
  // Non-terminals: 0=S, 1=Stem, 2=Loop
  let g2_rules : Array[PcfgRule] = [
    { lhs: 0, rhs: [NT(1)], prob: 0.45 },               // S -> Stem
    { lhs: 0, rhs: [NT(0), NT(0)], prob: 0.35 },        // S -> S S (multi-branch)
    { lhs: 0, rhs: [NT(2)], prob: 0.20 },               // S -> Loop
    { lhs: 1, rhs: [T(0), NT(0), T(1)], prob: 0.30 },   // Stem -> A S U
    { lhs: 1, rhs: [T(1), NT(0), T(0)], prob: 0.22 },   // Stem -> U S A
    { lhs: 1, rhs: [T(2), NT(0), T(3)], prob: 0.28 },   // Stem -> G S C
    { lhs: 1, rhs: [T(3), NT(0), T(2)], prob: 0.20 },   // Stem -> C S G
    { lhs: 2, rhs: [T(4)], prob: 0.55 },                // Loop -> .
    { lhs: 2, rhs: [T(4), NT(2)], prob: 0.30 },         // Loop -> . Loop
    { lhs: 2, rhs: [T(0), NT(2)], prob: 0.15 },         // Loop -> A Loop (unpaired A bulge)
  ]
  let g2 = Grammar::new(3, 0, g2_rules)
  let s2 : Array[Array[Int]] = [
    [2, 0, 4, 4, 1, 3],                         // G A . . U C
    [0, 2, 4, 3, 1, 0, 2, 4, 4, 3, 1],          // A G . C U A G . . C U
    [2, 0, 0, 4, 1, 1, 3, 4, 2, 4, 3],          // G A A . U U C . G . C
  ]
  corpus.push((g2, s2))

  corpus
}

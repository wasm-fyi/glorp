///|
/// ASP Logic Program AST, Rule/Body Interning, and Benchmark Instance Suite.
/// Supports Normal Rules, Choice Rules, and Integrity Constraints.

pub struct Rule {
  heads : Array[Int] // 1-based atom IDs; empty => integrity constraint
  is_choice : Bool
  pos : Array[Int]
  neg : Array[Int]
  body_id : Int // 0-based body index assigned during compilation
}

pub struct BodyDef {
  pos : Array[Int]
  neg : Array[Int]
  var_id : Int // 1-based solver variable ID (> num_atoms)
}

pub struct AspProgram {
  num_atoms : Int
  rules : Array[Rule]
  bodies : Array[BodyDef]
  // For each atom 1..num_atoms: list of body indices (0-based) that support it
  atom_supports : Array[Array[Int]]
  // For each body 0..num_bodies-1: list of head atoms supported by it
  body_heads : Array[Array[Int]]
  // Positive dependency graph: atom -> list of positive body atoms it depends on
  pdg_deps : Array[Array[Int]]
}

pub fn Rule::normal(head : Int, pos : Array[Int], neg : Array[Int]) -> Rule {
  { heads: [head], is_choice: false, pos, neg, body_id: -1 }
}

pub fn Rule::choice(heads : Array[Int], pos : Array[Int], neg : Array[Int]) -> Rule {
  { heads, is_choice: true, pos, neg, body_id: -1 }
}

pub fn Rule::constraint(pos : Array[Int], neg : Array[Int]) -> Rule {
  { heads: [], is_choice: false, pos, neg, body_id: -1 }
}

fn arrays_eq(a : Array[Int], b : Array[Int]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn sort_unique(arr : Array[Int]) -> Array[Int] {
  let out = arr.copy()
  // Insertion sort (rule bodies are small)
  for i = 1; i < out.length(); i = i + 1 {
    let key = out[i]
    let mut j = i - 1
    while j >= 0 && out[j] > key {
      out[j + 1] = out[j]
      j = j - 1
    }
    out[j + 1] = key
  }
  let uniq : Array[Int] = []
  for i = 0; i < out.length(); i = i + 1 {
    if i == 0 || out[i] != out[i - 1] {
      uniq.push(out[i])
    }
  }
  uniq
}

pub fn compile_program(num_atoms : Int, raw_rules : Array[Rule]) -> AspProgram {
  let bodies : Array[BodyDef] = []
  let rules : Array[Rule] = []

  for r_idx = 0; r_idx < raw_rules.length(); r_idx = r_idx + 1 {
    let r = raw_rules[r_idx]
    let spos = sort_unique(r.pos)
    let sneg = sort_unique(r.neg)
    // Tautological body (p and not p) can never fire; skip rule
    let mut clash = false
    for i = 0; i < spos.length(); i = i + 1 {
      for j = 0; j < sneg.length(); j = j + 1 {
        if spos[i] == sneg[j] {
          clash = true
          break
        }
      }
      if clash {
        break
      }
    }
    if clash {
      continue
    }

    let mut bid = -1
    for b = 0; b < bodies.length(); b = b + 1 {
      if arrays_eq(bodies[b].pos, spos) && arrays_eq(bodies[b].neg, sneg) {
        bid = b
        break
      }
    }
    if bid < 0 {
      bid = bodies.length()
      bodies.push({ pos: spos, neg: sneg, var_id: num_atoms + 1 + bid })
    }
    rules.push({
      heads: r.heads.copy(),
      is_choice: r.is_choice,
      pos: spos,
      neg: sneg,
      body_id: bid,
    })
  }

  let atom_supports : Array[Array[Int]] = Array::makei(num_atoms + 1, fn(_) { [] })
  let body_heads : Array[Array[Int]] = Array::makei(bodies.length(), fn(_) { [] })
  let pdg_deps : Array[Array[Int]] = Array::makei(num_atoms + 1, fn(_) { [] })

  for i = 0; i < rules.length(); i = i + 1 {
    let r = rules[i]
    let bid = r.body_id
    for h_i = 0; h_i < r.heads.length(); h_i = h_i + 1 {
      let h = r.heads[h_i]
      if !atom_supports[h].contains(bid) {
        atom_supports[h].push(bid)
      }
      if !body_heads[bid].contains(h) {
        body_heads[bid].push(h)
      }
      for p_i = 0; p_i < r.pos.length(); p_i = p_i + 1 {
        let p = r.pos[p_i]
        if !pdg_deps[h].contains(p) {
          pdg_deps[h].push(p)
        }
      }
    }
  }

  { num_atoms, rules, bodies, atom_supports, body_heads, pdg_deps }
}

///|
/// Verify candidate answer set `model` (1-based booleans) via Gelfond-Lifschitz Reduct P^M.
pub fn verify_stable_model(prog : AspProgram, model : Array[Bool]) -> Bool {
  // 1. Check all constraints and build reduct rules
  let reduct_heads : Array[Int] = []
  let reduct_pos : Array[Array[Int]] = []
  for i = 0; i < prog.rules.length(); i = i + 1 {
    let r = prog.rules[i]
    let mut neg_violated = false
    for j = 0; j < r.neg.length(); j = j + 1 {
      if model[r.neg[j]] {
        neg_violated = true
        break
      }
    }
    if neg_violated {
      continue
    }
    if r.heads.length() == 0 {
      // Integrity constraint: must NOT have all pos atoms in model
      let mut all_pos = true
      for j = 0; j < r.pos.length(); j = j + 1 {
        if !model[r.pos[j]] {
          all_pos = false
          break
        }
      }
      if all_pos {
        return false
      }
    } else if !r.is_choice {
      let h = r.heads[0]
      reduct_heads.push(h)
      reduct_pos.push(r.pos)
    } else {
      // Choice rule: keep h :- pos for each head h present in model
      for k = 0; k < r.heads.length(); k = k + 1 {
        let h = r.heads[k]
        if model[h] {
          reduct_heads.push(h)
          reduct_pos.push(r.pos)
        }
      }
    }
  }

  // 2. Least fixpoint of P^M
  let lfp : Array[Bool] = Array::make(prog.num_atoms + 1, false)
  let mut changed = true
  while changed {
    changed = false
    for i = 0; i < reduct_heads.length(); i = i + 1 {
      let h = reduct_heads[i]
      if lfp[h] {
        continue
      }
      let pos = reduct_pos[i]
      let mut ready = true
      for j = 0; j < pos.length(); j = j + 1 {
        if !lfp[pos[j]] {
          ready = false
          break
        }
      }
      if ready {
        lfp[h] = true
        changed = true
      }
    }
  }

  for a = 1; a <= prog.num_atoms; a = a + 1 {
    if lfp[a] != model[a] {
      return false
    }
  }
  true
}

///|
/// Instance 1: Directed Hamiltonian Cycle ASP encoding (non-tight positive reachability).
pub fn gen_hamiltonian_instance(
  n : Int,
  edges : Array[(Int, Int)],
) -> AspProgram {
  // Atoms:
  //   in_edge(e_idx) : 1 .. m
  //   reached(v)     : m + 1 .. m + n
  let m = edges.length()
  let num_atoms = m + n
  let in_atom = fn(e : Int) -> Int { 1 + e }
  let reach_atom = fn(v : Int) -> Int { m + 1 + v }

  let rules : Array[Rule] = []
  // Choice for each edge: { in(u, v) } :- .
  for e = 0; e < m; e = e + 1 {
    rules.push(Rule::choice([in_atom(e)], [], []))
  }
  // Out-degree == 1 and In-degree == 1 constraints
  for v = 0; v < n; v = v + 1 {
    let out_e : Array[Int] = []
    let in_e : Array[Int] = []
    for e = 0; e < m; e = e + 1 {
      let (u, w) = edges[e]
      if u == v {
        out_e.push(in_atom(e))
      }
      if w == v {
        in_e.push(in_atom(e))
      }
    }
    // Cannot pick two outgoing edges
    for i = 0; i < out_e.length(); i = i + 1 {
      for j = i + 1; j < out_e.length(); j = j + 1 {
        rules.push(Rule::constraint([out_e[i], out_e[j]], []))
      }
    }
    // Must pick at least one outgoing edge
    rules.push(Rule::constraint([], out_e))
    // Cannot pick two incoming edges
    for i = 0; i < in_e.length(); i = i + 1 {
      for j = i + 1; j < in_e.length(); j = j + 1 {
        rules.push(Rule::constraint([in_e[i], in_e[j]], []))
      }
    }
    // Must pick at least one incoming edge
    rules.push(Rule::constraint([], in_e))
  }

  // Cyclic reachability from vertex 0:
  // reached(w) :- in(0, w).
  // reached(w) :- reached(u), in(u, w). (for u != 0)
  for e = 0; e < m; e = e + 1 {
    let (u, w) = edges[e]
    if u == 0 {
      rules.push(Rule::normal(reach_atom(w), [in_atom(e)], []))
    } else {
      rules.push(
        Rule::normal(reach_atom(w), [reach_atom(u), in_atom(e)], []),
      )
    }
  }
  // :- not reached(v). for all v
  for v = 0; v < n; v = v + 1 {
    rules.push(Rule::constraint([], [reach_atom(v)]))
  }

  compile_program(num_atoms, rules)
}

///|
/// Instance 2: Graph 3-Coloring + Non-Tight Monotone Reachability Check.
pub fn gen_3col_reach_instance(
  n : Int,
  edges : Array[(Int, Int)],
) -> AspProgram {
  // color(v, c) = 1 + v*3 + c (c in 0..2), reach(v) = 1 + n*3 + v
  let num_atoms = n * 4
  let col = fn(v : Int, c : Int) -> Int { 1 + v * 3 + c }
  let reach = fn(v : Int) -> Int { 1 + n * 3 + v }

  let rules : Array[Rule] = []
  for v = 0; v < n; v = v + 1 {
    rules.push(Rule::choice([col(v, 0), col(v, 1), col(v, 2)], [], []))
    rules.push(Rule::constraint([], [col(v, 0), col(v, 1), col(v, 2)]))
    rules.push(Rule::constraint([col(v, 0), col(v, 1)], []))
    rules.push(Rule::constraint([col(v, 0), col(v, 2)], []))
    rules.push(Rule::constraint([col(v, 1), col(v, 2)], []))
  }
  // Pin vertex 0 to color 0 to break trivial symmetry
  rules.push(Rule::normal(col(0, 0), [], []))

  for i = 0; i < edges.length(); i = i + 1 {
    let (u, v) = edges[i]
    for c = 0; c < 3; c = c + 1 {
      rules.push(Rule::constraint([col(u, c), col(v, c)], []))
    }
    // Positive reachability among distinct colors: creates cyclic PDG SCCs!
    rules.push(Rule::normal(reach(v), [reach(u)], [col(u, 2)]))
    rules.push(Rule::normal(reach(u), [reach(v)], [col(v, 1)]))
  }
  rules.push(Rule::normal(reach(0), [], []))
  for v = 0; v < n; v = v + 1 {
    rules.push(Rule::constraint([], [reach(v)]))
  }
  compile_program(num_atoms, rules)
}

///|
/// Instance 3: Positive Self-Supporting Cycle + Odd Loop UNSAT Probe.
pub fn gen_non_tight_loop_suite(with_odd_loop : Bool) -> AspProgram {
  // Atoms 1..7:
  // a1 :- a2.  a2 :- a1.  (unfounded loop -> both must be false!)
  // {a3}.
  // a4 :- a5, not a3.  a5 :- a4.  a4 :- a6.  {a6} :- a3.
  // If with_odd_loop: a7 :- not a7. (isolated odd loop -> UNSAT!)
  let rules : Array[Rule] = [
    Rule::normal(1, [2], []),
    Rule::normal(2, [1], []),
    Rule::choice([3], [], []),
    Rule::normal(4, [5], [3]),
    Rule::normal(5, [4], []),
    Rule::normal(4, [6], []),
    Rule::choice([6], [3], []),
  ]
  if with_odd_loop {
    rules.push(Rule::normal(7, [], [7]))
    compile_program(7, rules)
  } else {
    compile_program(6, rules)
  }
}

// Capture-avoiding De Bruijn Lambda-Calculus Beta Reducer.
//
// Every shift and substitution allocates fresh ephemeral `DbTerm` nodes in the
// WasmGC nursery, exercising high-frequency short-lived tree construction and
// structural rewriting.

fn db_shift(term : DbTerm, delta : Int, cutoff : Int, stats : GenStats) -> DbTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match term {
    DInt(n) => DInt(n)
    DVar(k) => if k >= cutoff { DVar(k + delta) } else { DVar(k) }
    DLam(body) => DLam(db_shift(body, delta, cutoff + 1, stats))
    DApp(f, a) =>
      DApp(db_shift(f, delta, cutoff, stats), db_shift(a, delta, cutoff, stats))
  }
}

fn db_subst(
  term : DbTerm,
  idx : Int,
  replacement : DbTerm,
  stats : GenStats,
) -> DbTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match term {
    DInt(n) => DInt(n)
    DVar(k) =>
      if k == idx {
        db_shift(replacement, idx, 0, stats)
      } else if k > idx {
        DVar(k - 1)
      } else {
        DVar(k)
      }
    DLam(body) => DLam(db_subst(body, idx + 1, replacement, stats))
    DApp(f, a) =>
      DApp(
        db_subst(f, idx, replacement, stats),
        db_subst(a, idx, replacement, stats),
      )
  }
}

// Single normal-order (leftmost-outermost) beta-reduction step
fn db_step_normal(term : DbTerm, stats : GenStats) -> (DbTerm, Bool) {
  match term {
    DApp(DLam(body), arg) => {
      stats.beta_steps = stats.beta_steps + 1
      let res = db_subst(body, 0, arg, stats)
      (res, true)
    }
    DApp(f, a) => {
      let (f2, changed_f) = db_step_normal(f, stats)
      if changed_f {
        stats.alloc_nodes = stats.alloc_nodes + 1
        return (DApp(f2, a), true)
      }
      let (a2, changed_a) = db_step_normal(a, stats)
      if changed_a {
        stats.alloc_nodes = stats.alloc_nodes + 1
        return (DApp(f, a2), true)
      }
      (term, false)
    }
    DLam(body) => {
      let (b2, changed) = db_step_normal(body, stats)
      if changed {
        stats.alloc_nodes = stats.alloc_nodes + 1
        (DLam(b2), true)
      } else {
        (term, false)
      }
    }
    _ => (term, false)
  }
}

pub fn db_normalize(term : DbTerm, max_steps : Int, stats : GenStats) -> DbTerm {
  let mut cur = term
  let mut steps = 0
  while steps < max_steps {
    let (next, changed) = db_step_normal(cur, stats)
    if !changed {
      break
    }
    cur = next
    steps = steps + 1
  }
  cur
}

// Decode a normalized Church numeral `\f. \x. f (f (... x))` to its integer value
pub fn decode_church_db(term : DbTerm) -> Int {
  match term {
    DLam(DLam(body)) => {
      let mut cur = body
      let mut count = 0
      while true {
        match cur {
          DVar(0) => return count
          DApp(DVar(1), rest) => {
            count = count + 1
            cur = rest
          }
          _ => return -1
        }
      }
      count
    }
    _ => -1
  }
}

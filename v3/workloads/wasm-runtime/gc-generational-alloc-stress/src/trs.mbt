// First-Order Equational Term Rewriting System (TRS) Engine.
//
// Supports:
//   - Rule indexing by root function symbol (`@hashmap.HashMap[String, Array[RewriteRule]]`)
//   - First-order pattern matching with ephemeral substitution tables
//   - Bottom-up (innermost) normalization with constant-folding hooks
//   - Generational memoization cache (`TrsCache`) with sliding eviction via `@deque.Deque`

pub struct TrsEngine {
  rules_by_head : @hashmap.HashMap[String, Array[RewriteRule]]
  memo : @hashmap.HashMap[UInt64, RewriteTerm]
  memo_ring : @deque.Deque[UInt64]
  memo_cap : Int
}

pub fn TrsEngine::new(rules : Array[RewriteRule], memo_cap : Int) -> TrsEngine {
  let rules_by_head : @hashmap.HashMap[String, Array[RewriteRule]] = @hashmap.HashMap(
    [],
  )
  for i = 0; i < rules.length(); i = i + 1 {
    let r = rules[i]
    match r.lhs {
      RFun(head, _) =>
        match rules_by_head.get(head) {
          Some(arr) => arr.push(r)
          None => rules_by_head.set(head, [r])
        }
      _ => ()
    }
  }
  {
    rules_by_head,
    memo: @hashmap.HashMap([]),
    memo_ring: @deque.Deque([], capacity=memo_cap + 16),
    memo_cap,
  }
}

fn subst_lookup(env : Array[(Int, RewriteTerm)], vid : Int) -> RewriteTerm? {
  for i = 0; i < env.length(); i = i + 1 {
    if env[i].0 == vid {
      return Some(env[i].1)
    }
  }
  None
}

// First-order pattern matching (handles non-linear patterns like `sub(X, X) -> 0`)
fn match_pattern(
  pat : RewriteTerm,
  term : RewriteTerm,
  env : Array[(Int, RewriteTerm)],
) -> Bool {
  match pat {
    RVar(vid) =>
      match subst_lookup(env, vid) {
        Some(existing) => trs_eq(existing, term)
        None => {
          env.push((vid, term))
          true
        }
      }
    RConst(c) =>
      match term {
        RConst(tc) => c == tc
        _ => false
      }
    RFun(pname, pargs) =>
      match term {
        RFun(tname, targs) => {
          if pname != tname || pargs.length() != targs.length() {
            return false
          }
          for i = 0; i < pargs.length(); i = i + 1 {
            if !match_pattern(pargs[i], targs[i], env) {
              return false
            }
          }
          true
        }
        _ => false
      }
  }
}

fn instantiate_rhs(
  rhs : RewriteTerm,
  env : Array[(Int, RewriteTerm)],
  stats : GenStats,
) -> RewriteTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match rhs {
    RVar(vid) =>
      match subst_lookup(env, vid) {
        Some(bound) => bound
        None => RVar(vid)
      }
    RConst(c) => RConst(c)
    RFun(name, args) => {
      let out : Array[RewriteTerm] = Array(capacity=args.length())
      for i = 0; i < args.length(); i = i + 1 {
        out.push(instantiate_rhs(args[i], env, stats))
      }
      RFun(name, out)
    }
  }
}

// Built-in arithmetic constant folding rule for symbolic algebra TRS
fn try_const_fold(term : RewriteTerm, stats : GenStats) -> (RewriteTerm, Bool) {
  match term {
    RFun(name, args) =>
      if args.length() == 2 {
        match (args[0], args[1]) {
          (RConst(a), RConst(b)) =>
            if name == "add" {
              stats.alloc_nodes = stats.alloc_nodes + 1
              stats.trs_steps = stats.trs_steps + 1
              (RConst(a + b), true)
            } else if name == "sub" {
              stats.alloc_nodes = stats.alloc_nodes + 1
              stats.trs_steps = stats.trs_steps + 1
              (RConst(a - b), true)
            } else if name == "mul" {
              stats.alloc_nodes = stats.alloc_nodes + 1
              stats.trs_steps = stats.trs_steps + 1
              (RConst(a * b), true)
            } else if name == "pow" && b >= 0 && b <= 8 {
              let mut res = 1
              for _i = 0; _i < b; _i = _i + 1 {
                res = res * a
              }
              stats.alloc_nodes = stats.alloc_nodes + 1
              stats.trs_steps = stats.trs_steps + 1
              (RConst(res), true)
            } else {
              (term, false)
            }
          _ => (term, false)
        }
      } else if args.length() == 1 && name == "neg" {
        match args[0] {
          RConst(a) => {
            stats.alloc_nodes = stats.alloc_nodes + 1
            stats.trs_steps = stats.trs_steps + 1
            (RConst(-a), true)
          }
          _ => (term, false)
        }
      } else {
        (term, false)
      }
    _ => (term, false)
  }
}

fn TrsEngine::apply_root_rule(
  self : TrsEngine,
  term : RewriteTerm,
  stats : GenStats,
) -> (RewriteTerm, Bool) {
  let (folded, did_fold) = try_const_fold(term, stats)
  if did_fold {
    return (folded, true)
  }
  match term {
    RFun(head, _) =>
      match self.rules_by_head.get(head) {
        Some(candidates) => {
          for i = 0; i < candidates.length(); i = i + 1 {
            let env : Array[(Int, RewriteTerm)] = []
            if match_pattern(candidates[i].lhs, term, env) {
              stats.trs_steps = stats.trs_steps + 1
              return (instantiate_rhs(candidates[i].rhs, env, stats), true)
            }
          }
          (term, false)
        }
        None => (term, false)
      }
    _ => (term, false)
  }
}

fn TrsEngine::memo_store(
  self : TrsEngine,
  key : UInt64,
  val : RewriteTerm,
) -> Unit {
  if self.memo.contains(key) {
    return
  }
  self.memo.set(key, val)
  self.memo_ring.push_back(key)
  while self.memo_ring.length() > self.memo_cap {
    match self.memo_ring.pop_front() {
      Some(old_k) => self.memo.remove(old_k)
      None => break
    }
  }
}

// Innermost normalization with fuel bound and generational memo table
pub fn TrsEngine::normalize(
  self : TrsEngine,
  term : RewriteTerm,
  fuel : Ref[Int],
  stats : GenStats,
) -> RewriteTerm {
  if fuel.val <= 0 {
    return term
  }
  let key = hash_trs(term, 0)
  match self.memo.get(key) {
    Some(cached) => {
      stats.tenured_hits = stats.tenured_hits + 1
      return cached
    }
    None => ()
  }

  let mut cur = term
  while fuel.val > 0 {
    // 1. Normalize all children first (innermost strategy)
    let rebuilt = match cur {
      RFun(name, args) => {
        let mut any_child_changed = false
        let new_args : Array[RewriteTerm] = Array(capacity=args.length())
        for i = 0; i < args.length(); i = i + 1 {
          let before_steps = stats.trs_steps
          let na = self.normalize(args[i], fuel, stats)
          if stats.trs_steps != before_steps {
            any_child_changed = true
          }
          new_args.push(na)
        }
        if any_child_changed {
          stats.alloc_nodes = stats.alloc_nodes + 1
          RFun(name, new_args)
        } else {
          cur
        }
      }
      _ => cur
    }
    // 2. Try root rewrite rule
    let (next, changed) = self.apply_root_rule(rebuilt, stats)
    if !changed {
      cur = rebuilt
      break
    }
    fuel.val = fuel.val - 1
    cur = next
  }

  self.memo_store(key, cur)
  cur
}

// Zanzibar Check, Expand, and LookupResources Evaluator with Cycle Detection,
// Zookie-Scoped Memoization, Multi-Value Cost Accounting, and Typed Audit Callbacks

pub struct Evaluator {
  schema : Schema
  graph : TupleGraph
  zookie : Int
  ctx : CheckContext
  memo : @hashmap.HashMap[CheckKey, CheckOutcome]
  stats : EvalStats
  audit_hook : (CheckKey, CheckOutcome, Int) -> Unit
}

pub fn new_evaluator(
  schema : Schema,
  graph : TupleGraph,
  zookie : Int,
  ctx : CheckContext,
  audit_hook : (CheckKey, CheckOutcome, Int) -> Unit,
) -> Evaluator {
  {
    schema,
    graph,
    zookie,
    ctx,
    memo: @hashmap.HashMap([], capacity=256),
    stats: new_eval_stats(),
    audit_hook,
  }
}

// Primary Check entry point returning multi-value (CheckOutcome, graph_hops)
pub fn Evaluator::check(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  user : String,
) -> (CheckOutcome, Int) {
  let visiting : @hashset.HashSet[CheckKey] = @hashset.HashSet([], capacity=32)
  let key : CheckKey = { object, relation, user }
  let (outcome, hops) = self.check_inner(key, visiting)
  self.stats.checks_executed = self.stats.checks_executed + 1
  (self.audit_hook)(key, outcome, hops)
  (outcome, hops)
}

fn Evaluator::check_inner(
  self : Evaluator,
  key : CheckKey,
  visiting : @hashset.HashSet[CheckKey],
) -> (CheckOutcome, Int) {
  // 1. Check memo cache first
  match self.memo.get(key) {
    Some(cached) => {
      self.stats.cache_hits = self.stats.cache_hits + 1
      return (cached, 1)
    }
    None => ()
  }

  // 2. Cycle detection on active recursion stack
  if visiting.contains(key) {
    self.stats.cycle_cutoffs = self.stats.cycle_cutoffs + 1
    return (CyclePruned, 1)
  }

  self.stats.cache_misses = self.stats.cache_misses + 1
  visiting.insert(key)

  let (outcome, hops) = match self.schema.get_rewrite(key.object.ns, key.relation) {
    None => self.eval_direct(key.object, key.relation, key.user, visiting)
    Some(rewrite) =>
      self.eval_rewrite(key.object, key.relation, key.user, rewrite, visiting)
  }

  visiting.remove(key)

  // Only memoize definitive outcomes (do not poison cache with CyclePruned!)
  if outcome != CyclePruned {
    self.memo.set(key, outcome)
  }
  (outcome, hops + 1)
}

fn Evaluator::eval_direct(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  user : String,
  visiting : @hashset.HashSet[CheckKey],
) -> (CheckOutcome, Int) {
  let fkey : TupleKey = { object, relation }
  let mut total_hops = 0
  let mut saw_cycle = false
  match self.graph.forward.get(fkey) {
    None => (Denied, 1)
    Some(tuples) => {
      for i = 0; i < tuples.length(); i = i + 1 {
        let t = tuples[i]
        if !tuple_visible_at(t, self.zookie) {
          continue
        }
        self.stats.tuples_scanned = self.stats.tuples_scanned + 1
        total_hops = total_hops + 1
        match t.subject {
          DirectUser(u) =>
            if u == user {
              if eval_caveat(t.caveat, self.ctx, self.stats) {
                return (Allowed, total_hops)
              }
            }
          Wildcard(_) =>
            if eval_caveat(t.caveat, self.ctx, self.stats) {
              return (Allowed, total_hops)
            }
          Userset(sub_obj, sub_rel) =>
            if sub_rel.length() > 0 {
              let sub_key : CheckKey = {
                object: sub_obj,
                relation: sub_rel,
                user,
              }
              let (res, h) = self.check_inner(sub_key, visiting)
              total_hops = total_hops + h
              if res == Allowed {
                if eval_caveat(t.caveat, self.ctx, self.stats) {
                  return (Allowed, total_hops)
                }
              } else if res == CyclePruned {
                saw_cycle = true
              }
            }
        }
      }
      if saw_cycle {
        (CyclePruned, total_hops)
      } else {
        (Denied, total_hops)
      }
    }
  }
}

fn Evaluator::eval_rewrite(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  user : String,
  rewrite : UsersetRewrite,
  visiting : @hashset.HashSet[CheckKey],
) -> (CheckOutcome, Int) {
  match rewrite {
    This => self.eval_direct(object, relation, user, visiting)
    ComputedUserset(target_rel) => {
      let ckey : CheckKey = { object, relation: target_rel, user }
      self.check_inner(ckey, visiting)
    }
    TupleToUserset(tupleset_rel, computed_rel) => {
      let fkey : TupleKey = { object, relation: tupleset_rel }
      let mut total_hops = 0
      let mut saw_cycle = false
      match self.graph.forward.get(fkey) {
        None => (Denied, 1)
        Some(tuples) => {
          for i = 0; i < tuples.length(); i = i + 1 {
            let t = tuples[i]
            if !tuple_visible_at(t, self.zookie) {
              continue
            }
            self.stats.tuples_scanned = self.stats.tuples_scanned + 1
            match t.subject {
              Userset(target_obj, _) => {
                self.stats.ttu_hops = self.stats.ttu_hops + 1
                let tkey : CheckKey = {
                  object: target_obj,
                  relation: computed_rel,
                  user,
                }
                let (res, h) = self.check_inner(tkey, visiting)
                total_hops = total_hops + h
                if res == Allowed {
                  if eval_caveat(t.caveat, self.ctx, self.stats) {
                    return (Allowed, total_hops)
                  }
                } else if res == CyclePruned {
                  saw_cycle = true
                }
              }
              _ => ()
            }
          }
          if saw_cycle {
            (CyclePruned, total_hops)
          } else {
            (Denied, total_hops)
          }
        }
      }
    }
    Union(branches) => {
      let mut total_hops = 0
      let mut saw_cycle = false
      for i = 0; i < branches.length(); i = i + 1 {
        let (res, h) = self.eval_rewrite(
          object,
          relation,
          user,
          branches[i],
          visiting,
        )
        total_hops = total_hops + h
        if res == Allowed {
          return (Allowed, total_hops)
        } else if res == CyclePruned {
          saw_cycle = true
        }
      }
      if saw_cycle {
        (CyclePruned, total_hops)
      } else {
        (Denied, total_hops)
      }
    }
    Intersection(branches) => {
      let mut total_hops = 0
      let mut saw_cycle = false
      for i = 0; i < branches.length(); i = i + 1 {
        let (res, h) = self.eval_rewrite(
          object,
          relation,
          user,
          branches[i],
          visiting,
        )
        total_hops = total_hops + h
        if res == Denied {
          return (Denied, total_hops)
        } else if res == CyclePruned {
          saw_cycle = true
        }
      }
      if saw_cycle {
        (CyclePruned, total_hops)
      } else {
        (Allowed, total_hops)
      }
    }
    Exclusion(base, subtract) => {
      let (base_res, h1) = self.eval_rewrite(
        object,
        relation,
        user,
        base,
        visiting,
      )
      if base_res != Allowed {
        return (base_res, h1)
      }
      let (sub_res, h2) = self.eval_rewrite(
        object,
        relation,
        user,
        subtract,
        visiting,
      )
      if sub_res == Allowed {
        (Denied, h1 + h2)
      } else {
        (Allowed, h1 + h2)
      }
    }
  }
}

// Zanzibar Expand API: materializes WasmGC UsersetTree for debugging & policy auditing
pub fn Evaluator::expand(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  max_depth : Int,
) -> ExpandTree {
  let visiting : @hashset.HashSet[TupleKey] = @hashset.HashSet([], capacity=32)
  self.expand_inner(object, relation, max_depth, visiting)
}

fn Evaluator::expand_inner(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  depth : Int,
  visiting : @hashset.HashSet[TupleKey],
) -> ExpandTree {
  if depth <= 0 {
    return DepthCutoff(object, relation)
  }
  let tkey : TupleKey = { object, relation }
  if visiting.contains(tkey) {
    return CycleCutoff(object, relation)
  }
  visiting.insert(tkey)
  let tree = match self.schema.get_rewrite(object.ns, relation) {
    None => self.expand_direct(object, relation)
    Some(rw) => self.expand_rewrite(object, relation, rw, depth - 1, visiting)
  }
  visiting.remove(tkey)
  tree
}

fn Evaluator::expand_direct(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
) -> ExpandTree {
  let subs : Array[Subject] = []
  let fkey : TupleKey = { object, relation }
  match self.graph.forward.get(fkey) {
    None => ()
    Some(tuples) =>
      for i = 0; i < tuples.length(); i = i + 1 {
        let t = tuples[i]
        if tuple_visible_at(t, self.zookie) {
          subs.push(t.subject)
        }
      }
  }
  LeafDirect(object, relation, subs)
}

fn Evaluator::expand_rewrite(
  self : Evaluator,
  object : ObjectRef,
  relation : String,
  rw : UsersetRewrite,
  depth : Int,
  visiting : @hashset.HashSet[TupleKey],
) -> ExpandTree {
  match rw {
    This => self.expand_direct(object, relation)
    ComputedUserset(target_rel) =>
      ComputedNode(
        target_rel,
        self.expand_inner(object, target_rel, depth, visiting),
      )
    TupleToUserset(tupleset_rel, computed_rel) => {
      let children : Array[ExpandTree] = []
      let fkey : TupleKey = { object, relation: tupleset_rel }
      match self.graph.forward.get(fkey) {
        None => ()
        Some(tuples) =>
          for i = 0; i < tuples.length(); i = i + 1 {
            let t = tuples[i]
            if !tuple_visible_at(t, self.zookie) {
              continue
            }
            match t.subject {
              Userset(target_obj, _) =>
                children.push(
                  self.expand_inner(target_obj, computed_rel, depth, visiting),
                )
              _ => ()
            }
          }
      }
      TtuNode(tupleset_rel, computed_rel, children)
    }
    Union(branches) => {
      let out : Array[ExpandTree] = []
      for i = 0; i < branches.length(); i = i + 1 {
        out.push(
          self.expand_rewrite(object, relation, branches[i], depth, visiting),
        )
      }
      UnionNode(out)
    }
    Intersection(branches) => {
      let out : Array[ExpandTree] = []
      for i = 0; i < branches.length(); i = i + 1 {
        out.push(
          self.expand_rewrite(object, relation, branches[i], depth, visiting),
        )
      }
      IntersectionNode(out)
    }
    Exclusion(base, sub) =>
      ExclusionNode(
        self.expand_rewrite(object, relation, base, depth, visiting),
        self.expand_rewrite(object, relation, sub, depth, visiting),
      )
  }
}

// Zanzibar LookupResources: reverse-BFS candidate discovery + forward Check verification
pub fn Evaluator::lookup_resources(
  self : Evaluator,
  target_ns : String,
  target_rel : String,
  user : String,
) -> Array[ObjectRef] {
  let queue : @deque.Deque[TupleKey] = @deque.Deque([])
  let visited : @hashset.HashSet[TupleKey] = @hashset.HashSet([], capacity=64)
  let candidates : @hashset.HashSet[ObjectRef] = @hashset.HashSet([], capacity=32)
  let ordered_candidates : Array[ObjectRef] = []

  // Seed BFS from direct tuples referencing this user or wildcard
  match self.graph.reverse_user.get(user) {
    None => ()
    Some(tuples) =>
      for i = 0; i < tuples.length(); i = i + 1 {
        let t = tuples[i]
        if tuple_visible_at(t, self.zookie) {
          let tk : TupleKey = { object: t.object, relation: t.relation }
          if !visited.contains(tk) {
            visited.insert(tk)
            queue.push_back(tk)
          }
          if t.object.ns == target_ns && !candidates.contains(t.object) {
            candidates.insert(t.object)
            ordered_candidates.push(t.object)
          }
        }
      }
  }
  match self.graph.reverse_user.get("*:user") {
    None => ()
    Some(tuples) =>
      for i = 0; i < tuples.length(); i = i + 1 {
        let t = tuples[i]
        if tuple_visible_at(t, self.zookie) {
          let tk : TupleKey = { object: t.object, relation: t.relation }
          if !visited.contains(tk) {
            visited.insert(tk)
            queue.push_back(tk)
          }
          if t.object.ns == target_ns && !candidates.contains(t.object) {
            candidates.insert(t.object)
            ordered_candidates.push(t.object)
          }
        }
      }
  }

  // Propagate reverse userset & TTU object edges (bounded BFS)
  let mut steps = 0
  while steps < 512 {
    match queue.pop_front() {
      None => break
      Some(cur) => {
        steps = steps + 1
        // Propagate via exact userset references and empty-rel object links (TTU parents)
        let probe_keys : Array[TupleKey] = [
          cur,
          { object: cur.object, relation: "" },
          { object: cur.object, relation: "effective_member" },
          { object: cur.object, relation: "active_member" },
          { object: cur.object, relation: "effective_viewer" },
          { object: cur.object, relation: "effective_editor" },
        ]
        for pi = 0; pi < probe_keys.length(); pi = pi + 1 {
          match self.graph.reverse_userset.get(probe_keys[pi]) {
            None => ()
            Some(rtuples) =>
              for j = 0; j < rtuples.length(); j = j + 1 {
                let rt = rtuples[j]
                if !tuple_visible_at(rt, self.zookie) {
                  continue
                }
                let next_tk : TupleKey = {
                  object: rt.object,
                  relation: rt.relation,
                }
                if !visited.contains(next_tk) {
                  visited.insert(next_tk)
                  queue.push_back(next_tk)
                }
                if rt.object.ns == target_ns && !candidates.contains(rt.object) {
                  candidates.insert(rt.object)
                  ordered_candidates.push(rt.object)
                }
              }
          }
        }
      }
    }
  }

  // Verify each candidate via full forward Check (enforcing exclusions, intersections, caveats)
  let verified : Array[ObjectRef] = []
  for i = 0; i < ordered_candidates.length(); i = i + 1 {
    let cand = ordered_candidates[i]
    let (res, _) = self.check(cand, target_rel, user)
    if res == Allowed {
      verified.push(cand)
    }
  }
  verified
}

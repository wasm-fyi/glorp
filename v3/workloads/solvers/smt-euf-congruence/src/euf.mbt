// Nieuwenhuis-Oliveras Proof-Producing Congruence Closure (EUF)
// Curried Term DAG + Signature Table + Undoable Union-Find + Proof Forest

pub enum TermKind {
  Const(Int)
  App(Int, Int)
}

pub enum ProofLabel {
  NoLabel
  Direct(Int)
  Cong(Int, Int)
}

struct PendingMerge {
  a : Int
  b : Int
  label : ProofLabel
}

enum UndoOp {
  UndoSetRep(Int, Int)              // (node, old_rep)
  UndoClassPop(Int, Int)            // (root, old_len)
  UndoUsePop(Int, Int)              // (rep, old_len)
  UndoSigSet(UInt64, Int)           // (key, old_val_or_neg1)
  UndoPfEdge(Int, Int, ProofLabel)  // (node, old_parent, old_label)
}

pub struct EufSolver {
  terms : Array[TermKind]
  hash_cons : @hashmap.HashMap[UInt64, Int]
  rep : Array[Int]
  class_list : Array[Array[Int]]
  use_list : Array[Array[Int]]
  sig_table : @hashmap.HashMap[UInt64, Int]
  pf_parent : Array[Int]
  pf_label : Array[ProofLabel]
  undo_stack : Array[UndoOp]
  scopes : Array[Int]
  pending : Array[PendingMerge]
  mut merges_count : Int
  mut cong_merges : Int
}

fn pair_key(a : Int, b : Int) -> UInt64 {
  let ua = a.to_uint64() & 0xFFFFFFFFUL
  let ub = b.to_uint64() & 0xFFFFFFFFUL
  (ua << 32) | ub
}

pub fn EufSolver::new() -> EufSolver {
  {
    terms: Array::new(),
    hash_cons: @hashmap.new(),
    rep: Array::new(),
    class_list: Array::new(),
    use_list: Array::new(),
    sig_table: @hashmap.new(),
    pf_parent: Array::new(),
    pf_label: Array::new(),
    undo_stack: Array::new(),
    scopes: Array::new(),
    pending: Array::new(),
    merges_count: 0,
    cong_merges: 0,
  }
}

fn alloc_term_slot(self : EufSolver, kind : TermKind) -> Int {
  let id = self.terms.length()
  self.terms.push(kind)
  self.rep.push(id)
  let cl = Array::new()
  cl.push(id)
  self.class_list.push(cl)
  self.use_list.push(Array::new())
  self.pf_parent.push(-1)
  self.pf_label.push(NoLabel)
  id
}

pub fn EufSolver::mk_const(self : EufSolver, sym : Int) -> Int {
  let key = pair_key(-1, sym)
  match self.hash_cons.get(key) {
    Some(id) => id
    None => {
      let id = alloc_term_slot(self, Const(sym))
      self.hash_cons.set(key, id)
      id
    }
  }
}

pub fn EufSolver::mk_app(self : EufSolver, fn_term : Int, arg_term : Int) -> Int {
  let hc_key = pair_key(fn_term, arg_term)
  match self.hash_cons.get(hc_key) {
    Some(id) => id
    None => {
      let id = alloc_term_slot(self, App(fn_term, arg_term))
      self.hash_cons.set(hc_key, id)

      // Register in use_lists and congruence signature table under current reps
      let rl = self.rep[fn_term]
      let rr = self.rep[arg_term]
      self.undo_stack.push(UndoUsePop(rl, self.use_list[rl].length()))
      self.use_list[rl].push(id)
      if rr != rl {
        self.undo_stack.push(UndoUsePop(rr, self.use_list[rr].length()))
        self.use_list[rr].push(id)
      }
      let sk = pair_key(rl, rr)
      match self.sig_table.get(sk) {
        Some(existing) => {
          // Congruent immediately upon construction
          self.pending.push({ a: id, b: existing, label: Cong(id, existing) })
          propagate_pending(self)
        }
        None => record_sig_set(self, sk, id)
      }
      id
    }
  }
}

pub fn EufSolver::mk_call1(self : EufSolver, sym : Int, a0 : Int) -> Int {
  let f = self.mk_const(sym)
  self.mk_app(f, a0)
}

pub fn EufSolver::mk_call2(self : EufSolver, sym : Int, a0 : Int, a1 : Int) -> Int {
  let f1 = self.mk_call1(sym, a0)
  self.mk_app(f1, a1)
}

pub fn EufSolver::mk_call3(self : EufSolver, sym : Int, a0 : Int, a1 : Int, a2 : Int) -> Int {
  let f2 = self.mk_call2(sym, a0, a1)
  self.mk_app(f2, a2)
}

pub fn EufSolver::find(self : EufSolver, t : Int) -> Int {
  self.rep[t]
}

pub fn EufSolver::push(self : EufSolver) -> Unit {
  self.scopes.push(self.undo_stack.length())
}

pub fn EufSolver::pop(self : EufSolver) -> Unit {
  match self.scopes.pop() {
    None => ()
    Some(mark) => {
      while self.undo_stack.length() > mark {
        match self.undo_stack.pop() {
          None => break
          Some(UndoSetRep(node, old_r)) => self.rep[node] = old_r
          Some(UndoClassPop(root, old_len)) => {
            let cl = self.class_list[root]
            while cl.length() > old_len {
              let _ = cl.pop()
            }
          }
          Some(UndoUsePop(r, old_len)) => {
            let ul = self.use_list[r]
            while ul.length() > old_len {
              let _ = ul.pop()
            }
          }
          Some(UndoSigSet(key, old_val)) => {
            if old_val < 0 {
              self.sig_table.remove(key)
            } else {
              self.sig_table.set(key, old_val)
            }
          }
          Some(UndoPfEdge(node, old_p, old_lbl)) => {
            self.pf_parent[node] = old_p
            self.pf_label[node] = old_lbl
          }
        }
      }
      self.pending.clear()
    }
  }
}

fn record_sig_set(self : EufSolver, key : UInt64, new_val : Int) -> Unit {
  let prev = match self.sig_table.get(key) {
    Some(v) => v
    None => -1
  }
  self.undo_stack.push(UndoSigSet(key, prev))
  self.sig_table.set(key, new_val)
}

/// Reverses proof-forest parent pointers from `node` up to its proof root,
/// then links `node -> target` with `label`, recording undo operations.
fn link_proof_forest(self : EufSolver, a : Int, b : Int, label : ProofLabel) -> Unit {
  // Collect path from a up to its root
  let path = Array::new()
  let mut cur = a
  while cur >= 0 {
    path.push(cur)
    cur = self.pf_parent[cur]
  }
  // Reverse edges along path[0 .. path.length()-1]
  let mut i = path.length() - 1
  while i > 0 {
    let child = path[i - 1]
    let parent = path[i]
    let lbl = self.pf_label[child]
    self.undo_stack.push(UndoPfEdge(parent, self.pf_parent[parent], self.pf_label[parent]))
    self.pf_parent[parent] = child
    self.pf_label[parent] = lbl
    i = i - 1
  }
  self.undo_stack.push(UndoPfEdge(a, self.pf_parent[a], self.pf_label[a]))
  self.pf_parent[a] = b
  self.pf_label[a] = label
}

fn propagate_pending(self : EufSolver) -> Unit {
  while self.pending.length() > 0 {
    let pm = match self.pending.pop() {
      Some(v) => v
      None => break
    }
    let ra = self.rep[pm.a]
    let rb = self.rep[pm.b]
    if ra == rb {
      continue
    }

    // Small-into-large class merge
    let (small_r, large_r, pa, pb) = if self.class_list[ra].length() <= self.class_list[rb].length() {
      (ra, rb, pm.a, pm.b)
    } else {
      (rb, ra, pm.b, pm.a)
    }

    self.merges_count = self.merges_count + 1
    match pm.label {
      Cong(_, _) => self.cong_merges = self.cong_merges + 1
      _ => ()
    }

    link_proof_forest(self, pa, pb, pm.label)

    // Move all members of small_r into large_r
    let small_members = self.class_list[small_r]
    let large_members = self.class_list[large_r]
    self.undo_stack.push(UndoClassPop(large_r, large_members.length()))
    for i = 0; i < small_members.length(); i = i + 1 {
      let m = small_members[i]
      self.undo_stack.push(UndoSetRep(m, small_r))
      self.rep[m] = large_r
      large_members.push(m)
    }

    // Re-hash use_list[small_r] applications into signature table
    let small_uses = self.use_list[small_r]
    let large_uses = self.use_list[large_r]
    self.undo_stack.push(UndoUsePop(large_r, large_uses.length()))
    for i = 0; i < small_uses.length(); i = i + 1 {
      let app_id = small_uses[i]
      match self.terms[app_id] {
        App(lhs, rhs) => {
          let sig = pair_key(self.rep[lhs], self.rep[rhs])
          match self.sig_table.get(sig) {
            Some(existing) => {
              if self.rep[existing] != self.rep[app_id] {
                self.pending.push({ a: app_id, b: existing, label: Cong(app_id, existing) })
              }
            }
            None => {
              record_sig_set(self, sig, app_id)
              large_uses.push(app_id)
            }
          }
        }
        Const(_) => ()
      }
    }
  }
}

pub fn EufSolver::merge(self : EufSolver, a : Int, b : Int, eq_id : Int) -> Unit {
  if self.rep[a] == self.rep[b] {
    return
  }
  self.pending.push({ a, b, label: Direct(eq_id) })
  propagate_pending(self)
}

fn collect_ancestors(self : EufSolver, start : Int) -> Array[Int] {
  let path = Array::new()
  let mut cur = start
  while cur >= 0 {
    path.push(cur)
    cur = self.pf_parent[cur]
  }
  path
}

fn explain_rec(
  self : EufSolver,
  u : Int,
  v : Int,
  out_eqs : Array[Int],
  seen_eq : @hashmap.HashMap[Int, Bool],
) -> Unit {
  if u == v {
    return
  }
  let pa = collect_ancestors(self, u)
  let pb = collect_ancestors(self, v)
  let mut ia = pa.length() - 1
  let mut ib = pb.length() - 1
  if pa[ia] != pb[ib] {
    abort("explain called on non-equivalent terms")
  }
  // Walk down from root to find LCA
  while ia > 0 && ib > 0 && pa[ia - 1] == pb[ib - 1] {
    ia = ia - 1
    ib = ib - 1
  }
  let lca = pa[ia]

  // Collect edges u -> lca and v -> lca
  let pending_cong = Array::new()
  let mut cur = u
  while cur != lca {
    match self.pf_label[cur] {
      Direct(eid) => {
        if !seen_eq.contains(eid) {
          seen_eq.set(eid, true)
          out_eqs.push(eid)
        }
      }
      Cong(c1, c2) => pending_cong.push((c1, c2))
      NoLabel => abort("missing proof label on u->lca")
    }
    cur = self.pf_parent[cur]
  }
  cur = v
  while cur != lca {
    match self.pf_label[cur] {
      Direct(eid) => {
        if !seen_eq.contains(eid) {
          seen_eq.set(eid, true)
          out_eqs.push(eid)
        }
      }
      Cong(c1, c2) => pending_cong.push((c1, c2))
      NoLabel => abort("missing proof label on v->lca")
    }
    cur = self.pf_parent[cur]
  }

  // Recursively explain congruence subgoals
  for i = 0; i < pending_cong.length(); i = i + 1 {
    let (c1, c2) = pending_cong[i]
    match (self.terms[c1], self.terms[c2]) {
      (App(l1, r1), App(l2, r2)) => {
        explain_rec(self, l1, l2, out_eqs, seen_eq)
        explain_rec(self, r1, r2, out_eqs, seen_eq)
      }
      _ => abort("invalid congruence proof pair")
    }
  }
}

pub fn EufSolver::explain(self : EufSolver, u : Int, v : Int) -> Array[Int] {
  let out_eqs = Array::new()
  let seen_eq : @hashmap.HashMap[Int, Bool] = @hashmap.new()
  explain_rec(self, u, v, out_eqs, seen_eq)
  out_eqs
}

/// Independent ground-truth proof checker: builds a fresh EufSolver containing ONLY the
/// equalities listed in `proof_eq_ids` and verifies that `u == v` follows by congruence closure.
pub fn verify_proof(
  n_syms : Int,
  all_terms : Array[TermKind],
  all_eqs : Array[(Int, Int)],
  proof_eq_ids : Array[Int],
  u : Int,
  v : Int,
) -> Bool {
  let _ = n_syms
  let chk = EufSolver::new()
  let map_t = Array::make(all_terms.length(), -1)
  for i = 0; i < all_terms.length(); i = i + 1 {
    map_t[i] = match all_terms[i] {
      Const(s) => chk.mk_const(s)
      App(l, r) => chk.mk_app(map_t[l], map_t[r])
    }
  }
  for i = 0; i < proof_eq_ids.length(); i = i + 1 {
    let eid = proof_eq_ids[i]
    let (a, b) = all_eqs[eid]
    chk.merge(map_t[a], map_t[b], eid)
  }
  chk.find(map_t[u]) == chk.find(map_t[v])
}

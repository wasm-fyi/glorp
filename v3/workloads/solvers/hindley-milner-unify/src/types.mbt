// ============================================================================
// Union-Find Type-Term DAG, Robinson Unification & Level-Based Generalization
// ============================================================================

///|
pub suberror TypeError {
  OccursCheck(Int, Int)
  TypeMismatch(Int, Int)
  UnboundVar(String)
}

///|
pub enum TyLink {
  Unbound(Int, Int) // (var_id, binding_level)
  Link(Ty)
}

///|
pub struct TVarCell {
  mut link : TyLink
}

///|
pub enum Ty {
  TInt
  TBool
  TStr
  TVar(TVarCell)
  TList(Ty)
  TPair(Ty, Ty)
  TFun(Ty, Ty)
}

///|
pub struct Scheme {
  quant : Array[Int]
  body : Ty
}

///|
pub struct TypeCtx {
  mut next_id : Int
  mut unifications : Int
  mut generalizations : Int
  mut instantiations : Int
}

///|
pub fn TypeCtx::new() -> TypeCtx {
  { next_id: 0, unifications: 0, generalizations: 0, instantiations: 0 }
}

///|
pub fn TypeCtx::fresh_var(self : TypeCtx, level : Int) -> Ty {
  let id = self.next_id
  self.next_id = self.next_id + 1
  TVar({ link: Unbound(id, level) })
}

///|
/// Union-find path compression over type-variable links.
pub fn prune(ty : Ty) -> Ty {
  match ty {
    TVar(cell) =>
      match cell.link {
        Link(inner) => {
          let root = prune(inner)
          cell.link = Link(root)
          root
        }
        Unbound(_, _) => ty
      }
    _ => ty
  }
}

///|
fn ty_tag(ty : Ty) -> Int {
  match prune(ty) {
    TInt => 1
    TBool => 2
    TStr => 3
    TVar(_) => 4
    TList(_) => 5
    TPair(_, _) => 6
    TFun(_, _) => 7
  }
}

///|
/// Occurs-check combined with level adjustment so variables escaping a let
/// boundary cannot be erroneously generalized.
fn occurs_adjust(target_id : Int, target_level : Int, ty : Ty) -> Unit raise TypeError {
  match prune(ty) {
    TInt | TBool | TStr => ()
    TList(elem) => occurs_adjust(target_id, target_level, elem)
    TPair(a, b) => {
      occurs_adjust(target_id, target_level, a)
      occurs_adjust(target_id, target_level, b)
    }
    TFun(a, b) => {
      occurs_adjust(target_id, target_level, a)
      occurs_adjust(target_id, target_level, b)
    }
    TVar(cell) =>
      match cell.link {
        Unbound(id, lvl) => {
          if id == target_id {
            raise OccursCheck(target_id, target_level)
          }
          if lvl > target_level {
            cell.link = Unbound(id, target_level)
          }
        }
        Link(_) => ()
      }
  }
}

///|
/// Robinson first-order unification over the union-find type DAG.
pub fn TypeCtx::unify(self : TypeCtx, t1_in : Ty, t2_in : Ty) -> Unit raise TypeError {
  self.unifications = self.unifications + 1
  let t1 = prune(t1_in)
  let t2 = prune(t2_in)
  match (t1, t2) {
    (TInt, TInt) | (TBool, TBool) | (TStr, TStr) => ()
    (TList(a), TList(b)) => self.unify(a, b)
    (TPair(a1, a2), TPair(b1, b2)) => {
      self.unify(a1, b1)
      self.unify(a2, b2)
    }
    (TFun(a1, a2), TFun(b1, b2)) => {
      self.unify(a1, b1)
      self.unify(a2, b2)
    }
    (TVar(c1), TVar(c2)) =>
      match (c1.link, c2.link) {
        (Unbound(id1, lvl1), Unbound(id2, lvl2)) => {
          if id1 == id2 {
            return
          }
          if lvl1 < lvl2 {
            c2.link = Link(t1)
          } else {
            c1.link = Link(t2)
          }
        }
        _ => ()
      }
    (TVar(c1), _) =>
      match c1.link {
        Unbound(id1, lvl1) => {
          occurs_adjust(id1, lvl1, t2)
          c1.link = Link(t2)
        }
        Link(_) => ()
      }
    (_, TVar(c2)) =>
      match c2.link {
        Unbound(id2, lvl2) => {
          occurs_adjust(id2, lvl2, t1)
          c2.link = Link(t1)
        }
        Link(_) => ()
      }
    _ => raise TypeMismatch(ty_tag(t1), ty_tag(t2))
  }
}

///|
fn collect_free_above(
  level : Int,
  ty : Ty,
  seen : @hashmap.HashMap[Int, Bool],
  out : Array[Int],
) -> Unit {
  match prune(ty) {
    TInt | TBool | TStr => ()
    TList(e) => collect_free_above(level, e, seen, out)
    TPair(a, b) => {
      collect_free_above(level, a, seen, out)
      collect_free_above(level, b, seen, out)
    }
    TFun(a, b) => {
      collect_free_above(level, a, seen, out)
      collect_free_above(level, b, seen, out)
    }
    TVar(cell) =>
      match cell.link {
        Unbound(id, lvl) =>
          if lvl > level && !seen.contains(id) {
            seen[id] = true
            out.push(id)
          }
        Link(_) => ()
      }
  }
}

///|
/// Level-based let-generalization: only variables with level > current_level
/// are generalized, avoiding O(|env|) free-variable scans!
pub fn TypeCtx::generalize(self : TypeCtx, level : Int, ty : Ty) -> Scheme {
  self.generalizations = self.generalizations + 1
  let seen : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap::from_array([])
  let quant : Array[Int] = []
  collect_free_above(level, ty, seen, quant)
  { quant, body: ty }
}

///|
fn subst_ty(
  ty : Ty,
  subst : @hashmap.HashMap[Int, Ty],
  memo : @hashmap.HashMap[Int, Ty],
) -> Ty {
  match prune(ty) {
    TInt => TInt
    TBool => TBool
    TStr => TStr
    TList(e) => TList(subst_ty(e, subst, memo))
    TPair(a, b) => TPair(subst_ty(a, subst, memo), subst_ty(b, subst, memo))
    TFun(a, b) => TFun(subst_ty(a, subst, memo), subst_ty(b, subst, memo))
    TVar(cell) =>
      match cell.link {
        Unbound(id, _) =>
          match subst.get(id) {
            Some(fresh) => fresh
            None => ty
          }
        Link(_) => ty
      }
  }
}

///|
/// Instantiate quantified variables with fresh type variables at `level`.
pub fn TypeCtx::instantiate(
  self : TypeCtx,
  level : Int,
  scheme : Scheme,
) -> Ty {
  self.instantiations = self.instantiations + 1
  if scheme.quant.is_empty() {
    return scheme.body
  }
  let subst : @hashmap.HashMap[Int, Ty] = @hashmap.HashMap::from_array([])
  for i = 0; i < scheme.quant.length(); i = i + 1 {
    subst[scheme.quant[i]] = self.fresh_var(level)
  }
  let memo : @hashmap.HashMap[Int, Ty] = @hashmap.HashMap::from_array([])
  subst_ty(scheme.body, subst, memo)
}

///|
fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

///|
/// Alpha-normalized structural hash of an inferred type (renumbering free vars
/// by first-visit order so equivalent polymorphic types hash identically).
pub fn canonical_type_hash(ty : Ty) -> (UInt64, Int, Int) {
  let alpha : @hashmap.HashMap[Int, Int] = @hashmap.HashMap::from_array([])
  let mut next_alpha = 0
  let mut nodes = 0

  fn go(t : Ty, h0 : UInt64) -> UInt64 {
    nodes = nodes + 1
    match prune(t) {
      TInt => hash_mix(h0, 0x101UL)
      TBool => hash_mix(h0, 0x102UL)
      TStr => hash_mix(h0, 0x103UL)
      TList(e) => go(e, hash_mix(h0, 0x201UL))
      TPair(a, b) => {
        let h1 = go(a, hash_mix(h0, 0x301UL))
        go(b, h1)
      }
      TFun(a, b) => {
        let h1 = go(a, hash_mix(h0, 0x401UL))
        go(b, h1)
      }
      TVar(cell) =>
        match cell.link {
          Unbound(id, _) => {
            let aid = match alpha.get(id) {
              Some(v) => v
              None => {
                let v = next_alpha
                next_alpha = next_alpha + 1
                alpha[id] = v
                v
              }
            }
            hash_mix(h0, 0x5000UL + aid.to_uint64())
          }
          Link(_) => hash_mix(h0, 0x5FFFUL)
        }
    }
  }

  let h = go(ty, 14695981039346656037UL)
  (h, next_alpha, nodes)
}

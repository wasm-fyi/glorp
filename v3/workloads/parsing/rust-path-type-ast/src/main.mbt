///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = fnv_mix(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    acc = fnv_mix(acc, s[i].to_uint64())
  }
  acc
}

///|
priv struct AstStats {
  mut hash : UInt64
  mut path_segments : Int
  mut generic_args : Int
  mut turbofish_count : Int
  mut where_preds : Int
  mut lifetimes : Int
  id_set : @hashset.HashSet[String]
  bound_map : @hashmap.HashMap[String, Int]
}

///|
fn AstStats::new() -> AstStats {
  {
    hash: 14695981039346656037UL,
    path_segments: 0,
    generic_args: 0,
    turbofish_count: 0,
    where_preds: 0,
    lifetimes: 0,
    id_set: @hashset.HashSet::new(),
    bound_map: @hashmap.HashMap::new(),
  }
}

///|
fn AstStats::visit_const(self : AstStats, c : ConstExpr) -> Unit {
  match c {
    ConstLit(v) => self.hash = fnv_mix(self.hash, v.reinterpret_as_uint64())
    ConstBool(b) => self.hash = fnv_mix(self.hash, if b { 11UL } else { 13UL })
    ConstIdent(s) => {
      self.id_set.add(s)
      self.hash = hash_str(self.hash, s)
    }
    ConstBinOp(op, a, b) => {
      self.hash = hash_str(self.hash, op)
      self.visit_const(a)
      self.visit_const(b)
    }
    ConstNeg(x) => {
      self.hash = fnv_mix(self.hash, 29UL)
      self.visit_const(x)
    }
    ConstBlock(s) => self.hash = hash_str(self.hash, s)
  }
}

///|
fn AstStats::visit_arg(self : AstStats, a : GenericArg) -> Unit {
  self.generic_args += 1
  match a {
    ArgLifetime(lt) => {
      self.lifetimes += 1
      self.hash = hash_str(fnv_mix(self.hash, 101UL), lt.name)
    }
    ArgType(ty) => {
      self.hash = fnv_mix(self.hash, 102UL)
      self.visit_type(ty)
    }
    ArgConst(ce) => {
      self.hash = fnv_mix(self.hash, 103UL)
      self.visit_const(ce)
    }
    ArgAssocType(name, args, ty) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 104UL), name)
      for sub in args {
        self.visit_arg(sub)
      }
      self.visit_type(ty)
    }
    ArgAssocConst(name, ce) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 105UL), name)
      self.visit_const(ce)
    }
    ArgConstraint(name, args, bounds) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 106UL), name)
      for sub in args {
        self.visit_arg(sub)
      }
      for b in bounds {
        self.visit_bound(b)
      }
    }
  }
}

///|
fn AstStats::visit_segment(self : AstStats, seg : PathSegment) -> Unit {
  self.path_segments += 1
  self.id_set.add(seg.ident)
  self.hash = hash_str(self.hash, seg.ident)
  match seg.args {
    NoArgs => self.hash = fnv_mix(self.hash, 201UL)
    AngleBracketed(is_turbo, args) => {
      if is_turbo {
        self.turbofish_count += 1
      }
      self.hash = fnv_mix(self.hash, if is_turbo { 202UL } else { 203UL })
      for a in args {
        self.visit_arg(a)
      }
    }
    Parenthesized(inputs, ret) => {
      self.hash = fnv_mix(self.hash, 204UL)
      for inp in inputs {
        self.visit_type(inp)
      }
      match ret {
        Some(r) => self.visit_type(r)
        None => ()
      }
    }
  }
}

///|
fn AstStats::visit_path(self : AstStats, p : TypePath) -> Unit {
  self.hash = fnv_mix(self.hash, if p.leading_colon { 301UL } else { 302UL })
  for s in p.segments {
    self.visit_segment(s)
  }
}

///|
fn AstStats::visit_qself(self : AstStats, q : QSelfPath) -> Unit {
  self.hash = fnv_mix(self.hash, 350UL)
  self.visit_type(q.self_ty)
  match q.trait_path {
    Some(tp) => self.visit_path(tp)
    None => ()
  }
  for s in q.segments {
    self.visit_segment(s)
  }
}

///|
fn AstStats::visit_bound(self : AstStats, b : TypeParamBound) -> Unit {
  match b {
    TraitBound(poly, modifier) => {
      let mc = match modifier {
        BoundNone => 401UL
        BoundMaybe => 402UL
        BoundMaybeConst => 403UL
      }
      self.hash = fnv_mix(self.hash, mc)
      for gp in poly.bound_lifetimes {
        self.visit_gparam(gp)
      }
      self.visit_path(poly.path)
      if poly.path.segments.length() > 0 {
        let tname = poly.path.segments[poly.path.segments.length() - 1].ident
        let prev = self.bound_map.get(tname).unwrap_or(0)
        self.bound_map.set(tname, prev + 1)
      }
    }
    LifetimeBound(lt) => {
      self.lifetimes += 1
      self.hash = hash_str(fnv_mix(self.hash, 404UL), lt.name)
    }
    UseBound(caps) => {
      self.hash = fnv_mix(self.hash, 405UL)
      for c in caps {
        self.hash = hash_str(self.hash, c)
      }
    }
  }
}

///|
fn AstStats::visit_gparam(self : AstStats, gp : GenericParam) -> Unit {
  match gp {
    LifetimeParam(lt, bs) => {
      self.lifetimes += 1
      self.hash = hash_str(fnv_mix(self.hash, 501UL), lt.name)
      for b in bs {
        self.lifetimes += 1
        self.hash = hash_str(self.hash, b.name)
      }
    }
    TypeParam(name, bs, def_ty) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 502UL), name)
      for b in bs {
        self.visit_bound(b)
      }
      match def_ty {
        Some(t) => self.visit_type(t)
        None => ()
      }
    }
    ConstParam(name, ty, def_ce) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 503UL), name)
      self.visit_type(ty)
      match def_ce {
        Some(ce) => self.visit_const(ce)
        None => ()
      }
    }
  }
}

///|
fn AstStats::visit_where(self : AstStats, preds : Array[WherePredicate]) -> Unit {
  for p in preds {
    self.where_preds += 1
    match p {
      BoundPredicate(hrtb, ty, bs) => {
        self.hash = fnv_mix(self.hash, 601UL)
        for g in hrtb {
          self.visit_gparam(g)
        }
        self.visit_type(ty)
        for b in bs {
          self.visit_bound(b)
        }
      }
      LifetimePredicate(lt, bs) => {
        self.lifetimes += 1
        self.hash = hash_str(fnv_mix(self.hash, 602UL), lt.name)
        for b in bs {
          self.lifetimes += 1
          self.hash = hash_str(self.hash, b.name)
        }
      }
    }
  }
}

///|
fn AstStats::visit_type(self : AstStats, ty : RustType) -> Unit {
  match ty {
    TyPath(p) => self.visit_path(p)
    TyQSelf(q) => self.visit_qself(q)
    TyRef(lt, m, inner) => {
      let mc = match m {
        Mut => 701UL
        NotMut => 702UL
      }
      self.hash = fnv_mix(self.hash, mc)
      match lt {
        Some(l) => {
          self.lifetimes += 1
          self.hash = hash_str(self.hash, l.name)
        }
        None => ()
      }
      self.visit_type(inner)
    }
    TyPtr(m, inner) => {
      self.hash = fnv_mix(self.hash, match m { Mut => 703UL; NotMut => 704UL })
      self.visit_type(inner)
    }
    TyTuple(elems) => {
      self.hash = fnv_mix(self.hash, 705UL)
      for e in elems {
        self.visit_type(e)
      }
    }
    TySlice(inner) => {
      self.hash = fnv_mix(self.hash, 706UL)
      self.visit_type(inner)
    }
    TyArray(inner, len_e) => {
      self.hash = fnv_mix(self.hash, 707UL)
      self.visit_type(inner)
      self.visit_const(len_e)
    }
    TyFnPtr(hrtb, params, variadic, ret) => {
      self.hash = fnv_mix(self.hash, if variadic { 708UL } else { 709UL })
      for g in hrtb {
        self.visit_gparam(g)
      }
      for p in params {
        self.visit_type(p)
      }
      match ret {
        Some(r) => self.visit_type(r)
        None => ()
      }
    }
    TyImplTrait(bs) => {
      self.hash = fnv_mix(self.hash, 710UL)
      for b in bs {
        self.visit_bound(b)
      }
    }
    TyDynTrait(bs) => {
      self.hash = fnv_mix(self.hash, 711UL)
      for b in bs {
        self.visit_bound(b)
      }
    }
    TyInfer => self.hash = fnv_mix(self.hash, 712UL)
    TyNever => self.hash = fnv_mix(self.hash, 713UL)
    TyParen(inner) => {
      self.hash = fnv_mix(self.hash, 714UL)
      self.visit_type(inner)
    }
    TyMacro(p, body) => {
      self.hash = hash_str(fnv_mix(self.hash, 715UL), body)
      self.visit_path(p)
    }
  }
}

///|
fn AstStats::visit_expr(self : AstStats, e : ExprNode) -> Unit {
  match e {
    ExprPath(p) => self.visit_path(p)
    ExprQSelf(q) => self.visit_qself(q)
    ExprLit(s) => self.hash = hash_str(self.hash, s)
    ExprCall(callee, args) => {
      self.hash = fnv_mix(self.hash, 801UL)
      self.visit_expr(callee)
      for a in args {
        self.visit_expr(a)
      }
    }
    ExprMethodCall(recv, seg, args) => {
      self.hash = fnv_mix(self.hash, 802UL)
      self.visit_expr(recv)
      self.visit_segment(seg)
      for a in args {
        self.visit_expr(a)
      }
    }
    ExprField(recv, name) => {
      self.hash = hash_str(fnv_mix(self.hash, 803UL), name)
      self.visit_expr(recv)
    }
    ExprClosure(params, body) => {
      self.hash = fnv_mix(self.hash, 804UL)
      for p in params {
        self.hash = hash_str(self.hash, p)
      }
      self.visit_expr(body)
    }
    ExprTuple(items) => {
      self.hash = fnv_mix(self.hash, 805UL)
      for it in items {
        self.visit_expr(it)
      }
    }
    ExprBlock(stmts) => {
      self.hash = fnv_mix(self.hash, 806UL)
      for st in stmts {
        self.visit_expr(st)
      }
    }
  }
}

///|
fn AstStats::visit_item(self : AstStats, item : RustItem) -> Unit {
  match item {
    ItemFn(name, gens, params, ret, wh) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 901UL), name)
      for g in gens {
        self.visit_gparam(g)
      }
      for p in params {
        self.hash = hash_str(self.hash, p.name)
        self.visit_type(p.ty)
      }
      match ret {
        Some(r) => self.visit_type(r)
        None => ()
      }
      self.visit_where(wh)
    }
    ItemTypeAlias(name, gens, wh, ty) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 902UL), name)
      for g in gens {
        self.visit_gparam(g)
      }
      self.visit_where(wh)
      self.visit_type(ty)
    }
    ItemImpl(gens, trait_p, self_ty, wh, subs) => {
      self.hash = fnv_mix(self.hash, 903UL)
      for g in gens {
        self.visit_gparam(g)
      }
      match trait_p {
        Some(tp) => self.visit_path(tp)
        None => ()
      }
      self.visit_type(self_ty)
      self.visit_where(wh)
      for s in subs {
        self.visit_item(s)
      }
    }
    ItemTrait(name, gens, super_b, wh, subs) => {
      self.id_set.add(name)
      self.hash = hash_str(fnv_mix(self.hash, 904UL), name)
      for g in gens {
        self.visit_gparam(g)
      }
      for b in super_b {
        self.visit_bound(b)
      }
      self.visit_where(wh)
      for s in subs {
        self.visit_item(s)
      }
    }
    ItemExpr(e) => self.visit_expr(e)
    ItemStandaloneType(t) => self.visit_type(t)
  }
}

///|
fn build_rust_type_corpus() -> Array[String] {
  [
    "<T as core::iter::Iterator>::Item",
    "impl for<'a> Fn(&'a str) -> Result<_, Box<dyn std::error::Error + Send + Sync + 'static>>",
    "std::collections::BTreeMap<Cow<'static, str>, Vec<Arc<RwLock<Option<[u8; 32]>>>>>",
    "<[u8; 16 + 16] as core::convert::TryFrom<&'a [u8]>>::Error",
    "dyn for<'r, 's> FnMut(&'r mut Context<'s>, *const u8, *mut u8) -> Poll<Result<usize, !>> + Send",
    "impl Iterator<Item = Result<(usize, &'a [u8]), E>> + use<'a, E>",
    "for<'a> unsafe extern \"C\" fn(*const core::ffi::c_void, usize, ...) -> i32",
    "<Vec<T, A> as core::ops::Index<core::ops::Range<usize>>>::Output",
    "impl Future<Output = Result<BTreeSet<String>, <S as Service<Req>>::Error>> + Send + 'static",
    "Option<Pin<Box<dyn Stream<Item = Result<Bytes, io::Error>> + Send + 'a>>>",
  ]
}

///|
fn build_rust_item_corpus() -> String {
  let buf = StringBuilder(capacity=512)
  let src_block =
    #|type AssocResult<'a, T, E> where T: 'a = Result<<T as Iterator>::Item, E>;
    #|trait Service<Request>: Send + Sync where Request: Clone + 'static {
    #|  type Response;
    #|  type Error: std::fmt::Debug + Send;
    #|  type Future<'a>: Future<Output = Result<Self::Response, Self::Error>> + Send + 'a where Self: 'a;
    #|  fn call<'a>(&'a mut self, req: Request) -> Self::Future<'a>;
    #|}
    #|fn transform_pipeline<'a, 'b: 'a, I, F, T, E, const N: usize = 64>(
    #|  iter: I,
    #|  mapper: F,
    #|  buf: &'a mut [u8; N]
    #|) -> Result<Vec<(<I as Iterator>::Item, [u8; N])>, E>
    #|where
    #|  I: Iterator<Item = &'b str> + Send,
    #|  F: for<'r> FnMut(&'r str, &'a mut [u8]) -> Result<T, E> + Sync,
    #|  T: ?Sized + AsRef<[u8]> + 'a,
    #|  for<'k> &'k T: IntoIterator<Item = &'k u8>,
    #|{}
    #|impl<'a, K, V, S> Index<&'a str> for HashMap<K, V, S>
    #|where
    #|  K: Eq + Hash + Borrow<str>,
    #|  S: BuildHasher,
    #|{
    #|  type Output = V;
    #|  fn index(&self, key: &'a str) -> &V {}
    #|}
    #|vec.iter().filter(|x| x.is_ascii()).map::<Result<Vec<u8>, _>>(|b| b.parse::<u32>()).collect::<BTreeMap<_, Vec<(&str, [u8; 32])>>>();
    #|<std::collections::HashMap<String, Vec<u64>> as core::default::Default>::default().into_iter().collect::<Vec<_>>();
    #|core::mem::transmute::<*const [u8; 32], *const u128>(ptr);
    #|
  buf.write_string(src_block)
  buf.to_string()
}

///|
pub fn benchmark() -> UInt64 {
  let type_corpus = build_rust_type_corpus()
  let item_src = build_rust_item_corpus()
  let stats = AstStats::new()

  for round = 0; round < 20; round = round + 1 {
    for i = 0; i < type_corpus.length(); i = i + 1 {
      try {
        let toks = lex_rust(type_corpus[i])
        let p = RustParser::new(toks)
        let ty = p.parse_type()
        stats.visit_type(ty)
      } catch {
        RustLexError(_, l, c) => return (0xDEAD00000000UL | (l.to_uint64() << 16) | c.to_uint64())
        RustParseError(_, l, c) => return (0xDEAD10000000UL | (l.to_uint64() << 16) | c.to_uint64())
      }
    }

    try {
      let toks = lex_rust(item_src)
      let p = RustParser::new(toks)
      while !(p.cur().kind is Eof) {
        let item = p.parse_item()
        stats.visit_item(item)
      }
    } catch {
      RustLexError(_, l, c) => return (0xDEAD20000000UL | (l.to_uint64() << 16) | c.to_uint64())
      RustParseError(_, l, c) => return (0xDEAD30000000UL | (l.to_uint64() << 16) | c.to_uint64())
    }
  }

  let mut out = stats.hash
  out = fnv_mix(out, stats.path_segments.to_uint64())
  out = fnv_mix(out, stats.generic_args.to_uint64())
  out = fnv_mix(out, stats.turbofish_count.to_uint64())
  out = fnv_mix(out, stats.where_preds.to_uint64())
  out = fnv_mix(out, stats.lifetimes.to_uint64())
  out = fnv_mix(out, stats.id_set.length().to_uint64())
  out = fnv_mix(out, stats.bound_map.length().to_uint64())
  out
}

///|
/// Semantic analyzer, generic type instantiator, structural inheritance resolver,
/// and deterministic WasmGC AST checksum walker using moonbitlang/core HashMap/HashSet.
pub struct AnalysisStats {
  mut interfaces : Int
  mut type_aliases : Int
  mut unions : Int
  mut intersections : Int
  mut generics : Int
  mut arrow_fns : Int
  mut async_fns : Int
  mut await_points : Int
  mut resolved_props : Int
  mut instantiated_types : Int
  mut ast_hash : UInt64
}

///|
fn mix_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn mix_int(h : UInt64, v : Int) -> UInt64 {
  mix_u64(h, v.to_uint64())
}

///|
fn mix_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = mix_int(h, s.length())
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix_int(acc, s[i].to_int())
  }
  acc
}

///|
priv struct InterfaceDef {
  tparams : Array[TypeParam]
  bases : Array[TypeExpr]
  props : Array[PropSig]
}

///|
priv struct AliasDef {
  tparams : Array[TypeParam]
  body : TypeExpr
}

///|
/// Substitute generic type parameters with concrete type arguments across
/// the entire WasmGC TypeExpr algebra.
fn subst_type(ty : TypeExpr, env : @hashmap.HashMap[String, TypeExpr], depth : Int) -> TypeExpr {
  if depth > 12 {
    return ty
  }
  match ty {
    PrimType(_) | LiteralType(_) => ty
    TypeRef(name, args) => {
      if args.length() == 0 {
        match env.get(name) {
          Some(bound) => return bound
          None => ()
        }
      }
      let next_args : Array[TypeExpr] = []
      for i = 0; i < args.length(); i = i + 1 {
        next_args.push(subst_type(args[i], env, depth + 1))
      }
      TypeRef(name, next_args)
    }
    Union(items) => {
      let out : Array[TypeExpr] = []
      for i = 0; i < items.length(); i = i + 1 {
        out.push(subst_type(items[i], env, depth + 1))
      }
      Union(out)
    }
    Intersection(items) => {
      let out : Array[TypeExpr] = []
      for i = 0; i < items.length(); i = i + 1 {
        out.push(subst_type(items[i], env, depth + 1))
      }
      Intersection(out)
    }
    ArrayType(inner) => ArrayType(subst_type(inner, env, depth + 1))
    TupleType(elems) => {
      let out : Array[TypeExpr] = []
      for i = 0; i < elems.length(); i = i + 1 {
        out.push(subst_type(elems[i], env, depth + 1))
      }
      TupleType(out)
    }
    ObjectType(props) => {
      let out : Array[PropSig] = []
      for i = 0; i < props.length(); i = i + 1 {
        let p = props[i]
        out.push({
          name: p.name,
          optional: p.optional,
          is_readonly: p.is_readonly,
          is_method: p.is_method,
          type_params: p.type_params,
          params: p.params,
          ty: subst_type(p.ty, env, depth + 1),
        })
      }
      ObjectType(out)
    }
    FnType(tp, params, ret) => {
      let out_p : Array[Param] = []
      for i = 0; i < params.length(); i = i + 1 {
        let p = params[i]
        let nty : TypeExpr? = match p.ty {
          Some(t) => Some(subst_type(t, env, depth + 1))
          None => None
        }
        out_p.push({ name: p.name, optional: p.optional, is_rest: p.is_rest, ty: nty, default_val: p.default_val })
      }
      FnType(tp, out_p, subst_type(ret, env, depth + 1))
    }
    ConditionalType(c, ext, t, f) =>
      ConditionalType(
        subst_type(c, env, depth + 1),
        subst_type(ext, env, depth + 1),
        subst_type(t, env, depth + 1),
        subst_type(f, env, depth + 1),
      )
    KeyOf(inner) => KeyOf(subst_type(inner, env, depth + 1))
    ReadonlyType(inner) => ReadonlyType(subst_type(inner, env, depth + 1))
    InferType(_) => ty
    Generic(name, tp, body) => Generic(name, tp, subst_type(body, env, depth + 1))
  }
}

///|
fn hash_type_expr(
  ty : TypeExpr,
  aliases : @hashmap.HashMap[String, AliasDef],
  stats : AnalysisStats,
  depth : Int
) -> UInt64 {
  if depth > 24 {
    return mix_int(stats.ast_hash, 0x7FFF)
  }
  let mut h = stats.ast_hash
  match ty {
    PrimType(pk) => {
      let tag = match pk {
        TString => 1
        TNumber => 2
        TBoolean => 3
        TVoid => 4
        TNull => 5
        TUndefined => 6
        TNever => 7
        TUnknown => 8
        TAny => 9
        TBigInt => 10
      }
      h = mix_int(h, 0x100 + tag)
    }
    LiteralType(lv) =>
      match lv {
        LitStr(s) => h = mix_str(mix_int(h, 0x120), s)
        LitNum(v) => h = mix_int(mix_int(h, 0x121), v)
        LitBool(b) => h = mix_int(mix_int(h, 0x122), if b { 1 } else { 0 })
      }
    TypeRef(name, args) => {
      h = mix_str(mix_int(h, 0x130), name)
      h = mix_int(h, args.length())
      stats.ast_hash = h
      if args.length() > 0 {
        stats.generics += 1
        // Instantiate generic type alias when referenced with concrete arguments
        match aliases.get(name) {
          Some(al) =>
            if al.tparams.length() > 0 && depth < 6 {
              let env : @hashmap.HashMap[String, TypeExpr] = @hashmap.HashMap([])
              for i = 0; i < al.tparams.length(); i = i + 1 {
                if i < args.length() {
                  env.set(al.tparams[i].name, args[i])
                } else {
                  match al.tparams[i].default_ty {
                    Some(dt) => env.set(al.tparams[i].name, dt)
                    None => env.set(al.tparams[i].name, PrimType(TUnknown))
                  }
                }
              }
              let inst = subst_type(al.body, env, 0)
              stats.instantiated_types += 1
              stats.ast_hash = hash_type_expr(inst, aliases, stats, depth + 1)
            }
          None => ()
        }
      }
      for i = 0; i < args.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(args[i], aliases, stats, depth + 1)
      }
      return stats.ast_hash
    }
    Union(items) => {
      stats.unions += 1
      stats.ast_hash = mix_int(mix_int(h, 0x140), items.length())
      for i = 0; i < items.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(items[i], aliases, stats, depth + 1)
      }
      return stats.ast_hash
    }
    Intersection(items) => {
      stats.intersections += 1
      stats.ast_hash = mix_int(mix_int(h, 0x150), items.length())
      for i = 0; i < items.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(items[i], aliases, stats, depth + 1)
      }
      return stats.ast_hash
    }
    ArrayType(inner) => {
      stats.ast_hash = mix_int(h, 0x160)
      return hash_type_expr(inner, aliases, stats, depth + 1)
    }
    TupleType(elems) => {
      stats.ast_hash = mix_int(mix_int(h, 0x170), elems.length())
      for i = 0; i < elems.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(elems[i], aliases, stats, depth + 1)
      }
      return stats.ast_hash
    }
    ObjectType(props) => {
      stats.ast_hash = mix_int(mix_int(h, 0x180), props.length())
      for i = 0; i < props.length(); i = i + 1 {
        let p = props[i]
        stats.ast_hash = mix_str(stats.ast_hash, p.name)
        stats.ast_hash = mix_int(stats.ast_hash, (if p.optional { 1 } else { 0 }) | (if p.is_readonly { 2 } else { 0 }))
        stats.ast_hash = hash_type_expr(p.ty, aliases, stats, depth + 1)
      }
      return stats.ast_hash
    }
    FnType(tp, params, ret) => {
      if tp.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_int(mix_int(h, 0x190), params.length())
      for i = 0; i < params.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, params[i].name)
        match params[i].ty {
          Some(pt) => stats.ast_hash = hash_type_expr(pt, aliases, stats, depth + 1)
          None => ()
        }
      }
      return hash_type_expr(ret, aliases, stats, depth + 1)
    }
    ConditionalType(c, ext, t, f) => {
      stats.ast_hash = mix_int(h, 0x1A0)
      stats.ast_hash = hash_type_expr(c, aliases, stats, depth + 1)
      stats.ast_hash = hash_type_expr(ext, aliases, stats, depth + 1)
      stats.ast_hash = hash_type_expr(t, aliases, stats, depth + 1)
      return hash_type_expr(f, aliases, stats, depth + 1)
    }
    KeyOf(inner) => {
      stats.ast_hash = mix_int(h, 0x1B0)
      return hash_type_expr(inner, aliases, stats, depth + 1)
    }
    ReadonlyType(inner) => {
      stats.ast_hash = mix_int(h, 0x1C0)
      return hash_type_expr(inner, aliases, stats, depth + 1)
    }
    InferType(n) => {
      stats.ast_hash = mix_str(mix_int(h, 0x1C5), n)
      return stats.ast_hash
    }
    Generic(name, tp, body) => {
      stats.generics += 1
      stats.ast_hash = mix_int(mix_str(mix_int(h, 0x1D0), name), tp.length())
      for i = 0; i < tp.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, tp[i].name)
        match tp[i].constraint {
          Some(ct) => stats.ast_hash = hash_type_expr(ct, aliases, stats, depth + 1)
          None => ()
        }
      }
      return hash_type_expr(body, aliases, stats, depth + 1)
    }
  }
  stats.ast_hash = h
  h
}

///|
fn check_expr(
  expr : Expr,
  in_async : Bool,
  aliases : @hashmap.HashMap[String, AliasDef],
  stats : AnalysisStats
) -> Unit raise TsError {
  match expr {
    NumLit(v) => stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x201), v)
    FloatLit(s) => stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x202), s)
    StrLit(s) => stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x203), s)
    BoolLit(b) => stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x204), if b { 1 } else { 0 })
    NullLit => stats.ast_hash = mix_int(stats.ast_hash, 0x205)
    UndefinedLit => stats.ast_hash = mix_int(stats.ast_hash, 0x206)
    Ident(s) => stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x207), s)
    TemplateLit(quasis, exprs) => {
      stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x208), quasis.length())
      for i = 0; i < quasis.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, quasis[i])
      }
      for i = 0; i < exprs.length(); i = i + 1 {
        check_expr(exprs[i], in_async, aliases, stats)
      }
    }
    ArrayLit(elems) => {
      stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x209), elems.length())
      for i = 0; i < elems.length(); i = i + 1 {
        check_expr(elems[i], in_async, aliases, stats)
      }
    }
    ObjectLit(fields) => {
      stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x20A), fields.length())
      for i = 0; i < fields.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, fields[i].0)
        check_expr(fields[i].1, in_async, aliases, stats)
      }
    }
    Unary(op, inner) => {
      let tag = match op {
        Neg => 1
        Pos => 2
        Not => 3
        BitNot => 4
        TypeOfOp => 5
      }
      stats.ast_hash = mix_int(stats.ast_hash, 0x210 + tag)
      check_expr(inner, in_async, aliases, stats)
    }
    Binary(_, l, r) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x220)
      check_expr(l, in_async, aliases, stats)
      check_expr(r, in_async, aliases, stats)
    }
    Assign(_, l, r) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x221)
      check_expr(l, in_async, aliases, stats)
      check_expr(r, in_async, aliases, stats)
    }
    Ternary(c, t, f) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x222)
      check_expr(c, in_async, aliases, stats)
      check_expr(t, in_async, aliases, stats)
      check_expr(f, in_async, aliases, stats)
    }
    Call(callee, targs, args) => {
      stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x230), args.length())
      check_expr(callee, in_async, aliases, stats)
      if targs.length() > 0 {
        stats.generics += 1
        for i = 0; i < targs.length(); i = i + 1 {
          stats.ast_hash = hash_type_expr(targs[i], aliases, stats, 0)
        }
      }
      for i = 0; i < args.length(); i = i + 1 {
        check_expr(args[i], in_async, aliases, stats)
      }
    }
    Member(obj, prop, opt) => {
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, if opt { 0x232 } else { 0x231 }), prop)
      check_expr(obj, in_async, aliases, stats)
    }
    Index(obj, idx) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x233)
      check_expr(obj, in_async, aliases, stats)
      check_expr(idx, in_async, aliases, stats)
    }
    Await(inner) => {
      if !in_async {
        raise TypeCheckError("'await' expression is only allowed inside an async function", 101)
      }
      stats.await_points += 1
      stats.ast_hash = mix_int(stats.ast_hash, 0x240)
      check_expr(inner, in_async, aliases, stats)
    }
    AsExpr(inner, ty) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x241)
      check_expr(inner, in_async, aliases, stats)
      stats.ast_hash = hash_type_expr(ty, aliases, stats, 0)
    }
    NonNull(inner) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x242)
      check_expr(inner, in_async, aliases, stats)
    }
    ArrowFn(is_async, tparams, params, ret_ty, body) => {
      stats.arrow_fns += 1
      if is_async {
        stats.async_fns += 1
      }
      if tparams.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_int(stats.ast_hash, 0x250 + (if is_async { 1 } else { 0 }))
      for i = 0; i < params.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, params[i].name)
        match params[i].ty {
          Some(pt) => stats.ast_hash = hash_type_expr(pt, aliases, stats, 0)
          None => ()
        }
        match params[i].default_val {
          Some(dv) => check_expr(dv, in_async, aliases, stats)
          None => ()
        }
      }
      match ret_ty {
        Some(rt) => stats.ast_hash = hash_type_expr(rt, aliases, stats, 0)
        None => ()
      }
      match body {
        ExprBody(e) => check_expr(e, is_async, aliases, stats)
        BlockBody(stmts) =>
          for i = 0; i < stmts.length(); i = i + 1 {
            check_stmt(stmts[i], is_async, aliases, stats)
          }
      }
    }
    NewExpr(callee, targs, args) => {
      stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x260), args.length())
      check_expr(callee, in_async, aliases, stats)
      for i = 0; i < targs.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(targs[i], aliases, stats, 0)
      }
      for i = 0; i < args.length(); i = i + 1 {
        check_expr(args[i], in_async, aliases, stats)
      }
    }
  }
}

///|
fn check_stmt(
  stmt : Stmt,
  in_async : Bool,
  aliases : @hashmap.HashMap[String, AliasDef],
  stats : AnalysisStats
) -> Unit raise TsError {
  match stmt {
    Interface(name, tparams, bases, props, is_export) => {
      stats.interfaces += 1
      if tparams.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, if is_export { 0x301 } else { 0x300 }), name)
      for i = 0; i < bases.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(bases[i], aliases, stats, 0)
      }
      for i = 0; i < props.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, props[i].name)
        stats.ast_hash = hash_type_expr(props[i].ty, aliases, stats, 0)
      }
    }
    TypeAlias(name, tparams, ty, is_export) => {
      stats.type_aliases += 1
      if tparams.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, if is_export { 0x311 } else { 0x310 }), name)
      stats.ast_hash = hash_type_expr(ty, aliases, stats, 0)
    }
    EnumDecl(name, members, _) => {
      stats.ast_hash = mix_int(mix_str(mix_int(stats.ast_hash, 0x320), name), members.length())
      for i = 0; i < members.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, members[i].0)
        match members[i].1 {
          Some(e) => check_expr(e, false, aliases, stats)
          None => ()
        }
      }
    }
    FnDecl(name, is_async, tparams, params, ret_ty, body, is_export) => {
      if is_async {
        stats.async_fns += 1
      }
      if tparams.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_str(
        mix_int(stats.ast_hash, 0x330 + (if is_async { 2 } else { 0 }) + (if is_export { 1 } else { 0 })),
        name,
      )
      for i = 0; i < params.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, params[i].name)
        match params[i].ty {
          Some(pt) => stats.ast_hash = hash_type_expr(pt, aliases, stats, 0)
          None => ()
        }
        match params[i].default_val {
          Some(dv) => check_expr(dv, false, aliases, stats)
          None => ()
        }
      }
      match ret_ty {
        Some(rt) => stats.ast_hash = hash_type_expr(rt, aliases, stats, 0)
        None => ()
      }
      for i = 0; i < body.length(); i = i + 1 {
        check_stmt(body[i], is_async, aliases, stats)
      }
    }
    ClassDecl(name, tparams, ext, impls, members, _) => {
      if tparams.length() > 0 {
        stats.generics += 1
      }
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x340), name)
      match ext {
        Some(et) => stats.ast_hash = hash_type_expr(et, aliases, stats, 0)
        None => ()
      }
      for i = 0; i < impls.length(); i = i + 1 {
        stats.ast_hash = hash_type_expr(impls[i], aliases, stats, 0)
      }
      for i = 0; i < members.length(); i = i + 1 {
        match members[i] {
          ClassField(_, _, fname, fty, init) => {
            stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x341), fname)
            match fty {
              Some(t) => stats.ast_hash = hash_type_expr(t, aliases, stats, 0)
              None => ()
            }
            match init {
              Some(e) => check_expr(e, false, aliases, stats)
              None => ()
            }
          }
          ClassCtor(params, body) => {
            stats.ast_hash = mix_int(mix_int(stats.ast_hash, 0x342), params.length())
            for j = 0; j < params.length(); j = j + 1 {
              match params[j].ty {
                Some(t) => stats.ast_hash = hash_type_expr(t, aliases, stats, 0)
                None => ()
              }
            }
            for j = 0; j < body.length(); j = j + 1 {
              check_stmt(body[j], false, aliases, stats)
            }
          }
          ClassMethod(_, is_async, mname, mtp, params, ret, body) => {
            if is_async {
              stats.async_fns += 1
            }
            if mtp.length() > 0 {
              stats.generics += 1
            }
            stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x343), mname)
            for j = 0; j < params.length(); j = j + 1 {
              match params[j].ty {
                Some(t) => stats.ast_hash = hash_type_expr(t, aliases, stats, 0)
                None => ()
              }
            }
            match ret {
              Some(rt) => stats.ast_hash = hash_type_expr(rt, aliases, stats, 0)
              None => ()
            }
            for j = 0; j < body.length(); j = j + 1 {
              check_stmt(body[j], is_async, aliases, stats)
            }
          }
        }
      }
    }
    VarDecl(_, name, ty, init, _) => {
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x350), name)
      match ty {
        Some(t) => stats.ast_hash = hash_type_expr(t, aliases, stats, 0)
        None => ()
      }
      match init {
        Some(e) => check_expr(e, in_async, aliases, stats)
        None => ()
      }
    }
    Return(opt_e) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x360)
      match opt_e {
        Some(e) => check_expr(e, in_async, aliases, stats)
        None => ()
      }
    }
    BreakStmt => stats.ast_hash = mix_int(stats.ast_hash, 0x361)
    ContinueStmt => stats.ast_hash = mix_int(stats.ast_hash, 0x362)
    IfStmt(cond, tb, eb) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x370)
      check_expr(cond, in_async, aliases, stats)
      for i = 0; i < tb.length(); i = i + 1 {
        check_stmt(tb[i], in_async, aliases, stats)
      }
      match eb {
        Some(es) =>
          for i = 0; i < es.length(); i = i + 1 {
            check_stmt(es[i], in_async, aliases, stats)
          }
        None => ()
      }
    }
    WhileStmt(cond, body) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x371)
      check_expr(cond, in_async, aliases, stats)
      for i = 0; i < body.length(); i = i + 1 {
        check_stmt(body[i], in_async, aliases, stats)
      }
    }
    ForOfStmt(v, iter, body) => {
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x372), v)
      check_expr(iter, in_async, aliases, stats)
      for i = 0; i < body.length(); i = i + 1 {
        check_stmt(body[i], in_async, aliases, stats)
      }
    }
    TryCatch(tb, cv, cb, fb) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x373)
      match cv {
        Some(v) => stats.ast_hash = mix_str(stats.ast_hash, v)
        None => ()
      }
      for i = 0; i < tb.length(); i = i + 1 {
        check_stmt(tb[i], in_async, aliases, stats)
      }
      for i = 0; i < cb.length(); i = i + 1 {
        check_stmt(cb[i], in_async, aliases, stats)
      }
      match fb {
        Some(fs) =>
          for i = 0; i < fs.length(); i = i + 1 {
            check_stmt(fs[i], in_async, aliases, stats)
          }
        None => ()
      }
    }
    ThrowStmt(e) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x374)
      check_expr(e, in_async, aliases, stats)
    }
    ImportDecl(names, mod_path) => {
      stats.ast_hash = mix_str(mix_int(stats.ast_hash, 0x380), mod_path)
      for i = 0; i < names.length(); i = i + 1 {
        stats.ast_hash = mix_str(stats.ast_hash, names[i])
      }
    }
    ExprStmt(e) => {
      stats.ast_hash = mix_int(stats.ast_hash, 0x390)
      check_expr(e, in_async, aliases, stats)
    }
  }
}

///|
/// Resolve flattened properties for an interface across its `extends` graph,
/// raising TsError::TypeCheckError on cyclic interface inheritance.
fn resolve_interface_props(
  name : String,
  ifaces : @hashmap.HashMap[String, InterfaceDef],
  visiting : @hashset.HashSet[String],
  out_props : @hashmap.HashMap[String, TypeExpr]
) -> Unit raise TsError {
  if visiting.contains(name) {
    raise TypeCheckError("cyclic interface inheritance detected: " + name, 102)
  }
  match ifaces.get(name) {
    None => return
    Some(def) => {
      visiting.insert(name)
      for i = 0; i < def.bases.length(); i = i + 1 {
        match def.bases[i] {
          TypeRef(bname, bargs) => {
            let base_props : @hashmap.HashMap[String, TypeExpr] = @hashmap.HashMap([])
            resolve_interface_props(bname, ifaces, visiting, base_props)
            match ifaces.get(bname) {
              Some(bdef) => {
                let env : @hashmap.HashMap[String, TypeExpr] = @hashmap.HashMap([])
                for k = 0; k < bdef.tparams.length(); k = k + 1 {
                  if k < bargs.length() {
                    env.set(bdef.tparams[k].name, bargs[k])
                  }
                }
                base_props.each(fn(pk, pv) {
                  out_props.set(pk, subst_type(pv, env, 0))
                })
              }
              None => ()
            }
          }
          _ => ()
        }
      }
      for i = 0; i < def.props.length(); i = i + 1 {
        out_props.set(def.props[i].name, def.props[i].ty)
      }
      visiting.remove(name)
    }
  }
}

///|
/// Full semantic analysis pass over a parsed TypeScript WasmGC AST Program.
pub fn analyze_program(prog : Program) -> AnalysisStats raise TsError {
  let stats : AnalysisStats = {
    interfaces: 0,
    type_aliases: 0,
    unions: 0,
    intersections: 0,
    generics: 0,
    arrow_fns: 0,
    async_fns: 0,
    await_points: 0,
    resolved_props: 0,
    instantiated_types: 0,
    ast_hash: 14695981039346656037UL,
  }

  let ifaces : @hashmap.HashMap[String, InterfaceDef] = @hashmap.HashMap([])
  let aliases : @hashmap.HashMap[String, AliasDef] = @hashmap.HashMap([])
  let iface_order : Array[String] = []

  // Pass 1: Index all interfaces & type aliases into symbol tables
  for i = 0; i < prog.stmts.length(); i = i + 1 {
    match prog.stmts[i] {
      Interface(name, tparams, bases, props, _) => {
        ifaces.set(name, { tparams, bases, props })
        iface_order.push(name)
      }
      TypeAlias(name, tparams, ty, _) => {
        let body = match ty {
          Generic(_, _, inner) => inner
          _ => ty
        }
        aliases.set(name, { tparams, body })
      }
      _ => ()
    }
  }

  // Pass 2: Resolve interface inheritance graphs & substitute generic bases
  for i = 0; i < iface_order.length(); i = i + 1 {
    let iname = iface_order[i]
    let visiting : @hashset.HashSet[String] = @hashset.HashSet([])
    let resolved : @hashmap.HashMap[String, TypeExpr] = @hashmap.HashMap([])
    resolve_interface_props(iname, ifaces, visiting, resolved)
    stats.resolved_props += resolved.length()
    stats.ast_hash = mix_int(mix_str(stats.ast_hash, iname), resolved.length())
  }

  // Pass 3: Walk statements, check async/await scopes, instantiate generic types & hash AST
  for i = 0; i < prog.stmts.length(); i = i + 1 {
    check_stmt(prog.stmts[i], false, aliases, stats)
  }

  stats
}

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
fn elem_byte_size(s : String) -> Int {
  if s == "bool" || s == "uint8" || s == "int8" || s == "bytes1" {
    return 1
  }
  if s == "uint16" || s == "int16" || s == "bytes2" {
    return 2
  }
  if s == "uint32" || s == "int32" || s == "bytes4" {
    return 4
  }
  if s == "uint64" || s == "int64" || s == "bytes8" {
    return 8
  }
  if s == "uint96" || s == "int96" || s == "bytes12" {
    return 12
  }
  if s == "uint128" || s == "int128" || s == "bytes16" {
    return 16
  }
  if s == "address" || s == "address payable" || s == "bytes20" || s == "uint160" {
    return 20
  }
  32
}

///|
fn canonical_type_sig(ty : TypeName) -> String {
  match ty {
    TyElem(s) => {
      if s == "uint" {
        "uint256"
      } else if s == "int" {
        "int256"
      } else if s == "address payable" {
        "address"
      } else {
        s
      }
    }
    TyMapping(k, _, v, _) =>
      "mapping(" + canonical_type_sig(k) + "=>" + canonical_type_sig(v) + ")"
    TyArray(elem, _) => canonical_type_sig(elem) + "[]"
    TyUser(parts) => {
      let sb = StringBuilder(capacity=24)
      for i = 0; i < parts.length(); i = i + 1 {
        if i > 0 {
          sb.write_char('.')
        }
        sb.write_string(parts[i])
      }
      sb.to_string()
    }
    TyFn(_, _, _, _) => "function"
  }
}

///|
pub struct SolAnalysis {
  ast_hash : UInt64
  contracts : Int
  state_slots : Int
  mappings : Int
  payable_fns : Int
  assembly_blocks : Int
  selectors : Int
}

///|
fn type_byte_size(
  ty : TypeName,
  structs : @hashmap.HashMap[String, StructDef],
) -> Int {
  match ty {
    TyElem(s) => elem_byte_size(s)
    TyMapping(_, _, _, _) => 32
    TyArray(_, _) => 32
    TyFn(_, _, _, _) => 24
    TyUser(parts) => {
      if parts.length() == 1 {
        match structs.get(parts[0]) {
          Some(st) => {
            let mut slot_bytes = 0
            let mut slots = 1
            for f in st.fields {
              let sz = type_byte_size(f.ty, structs)
              if sz == 32 {
                if slot_bytes > 0 {
                  slots += 1
                  slot_bytes = 0
                }
                slots += 1
              } else if slot_bytes + sz > 32 {
                slots += 1
                slot_bytes = sz
              } else {
                slot_bytes += sz
              }
            }
            slots * 32
          }
          None => 20
        }
      } else {
        32
      }
    }
  }
}

///|
fn analyze_yul(
  y : YulStmt,
  h : UInt64,
  writes_storage : Ref[Bool],
) -> UInt64 {
  match y {
    YBlock(stmts) => {
      let mut acc = fnv_mix(h, 301UL)
      for s in stmts {
        acc = analyze_yul(s, acc, writes_storage)
      }
      acc
    }
    YLet(names, init) => {
      let mut acc = fnv_mix(h, 302UL)
      for nm in names {
        acc = hash_str(acc, nm)
      }
      match init {
        Some(e) => analyze_yul_expr(e, acc, writes_storage)
        None => acc
      }
    }
    YAssign(names, e) => {
      let mut acc = fnv_mix(h, 303UL)
      for nm in names {
        acc = hash_str(acc, nm)
      }
      analyze_yul_expr(e, acc, writes_storage)
    }
    YExpr(e) => analyze_yul_expr(e, fnv_mix(h, 304UL), writes_storage)
    YIf(c, b) => {
      let acc = analyze_yul_expr(c, fnv_mix(h, 305UL), writes_storage)
      analyze_yul(b, acc, writes_storage)
    }
    YSwitch(e, cases, def_b) => {
      let mut acc = analyze_yul_expr(e, fnv_mix(h, 306UL), writes_storage)
      for c in cases {
        acc = analyze_yul_expr(c.0, acc, writes_storage)
        acc = analyze_yul(c.1, acc, writes_storage)
      }
      match def_b {
        Some(d) => analyze_yul(d, acc, writes_storage)
        None => acc
      }
    }
    YFor(init, cond, post, body) => {
      let mut acc = analyze_yul(init, fnv_mix(h, 307UL), writes_storage)
      acc = analyze_yul_expr(cond, acc, writes_storage)
      acc = analyze_yul(post, acc, writes_storage)
      analyze_yul(body, acc, writes_storage)
    }
    YBreak => fnv_mix(h, 308UL)
    YContinue => fnv_mix(h, 309UL)
    YLeave => fnv_mix(h, 310UL)
    YFnDef(nm, ps, rs, body) => {
      let mut acc = hash_str(fnv_mix(h, 311UL), nm)
      for p in ps {
        acc = hash_str(acc, p)
      }
      for r in rs {
        acc = hash_str(acc, r)
      }
      analyze_yul(body, acc, writes_storage)
    }
  }
}

///|
fn analyze_yul_expr(
  e : YulExpr,
  h : UInt64,
  writes_storage : Ref[Bool],
) -> UInt64 {
  match e {
    YIdent(s) => hash_str(fnv_mix(h, 401UL), s)
    YLit(s) => hash_str(fnv_mix(h, 402UL), s)
    YCall(op, args) => {
      if op == "sstore" || op == "tstore" {
        writes_storage.val = true
      }
      let mut acc = hash_str(fnv_mix(h, 403UL), op)
      for a in args {
        acc = analyze_yul_expr(a, acc, writes_storage)
      }
      acc
    }
  }
}

///|
fn analyze_expr(e : Expr, h : UInt64) -> UInt64 {
  match e {
    EIdent(s) => hash_str(fnv_mix(h, 501UL), s)
    ENum(s, u) => {
      let acc = hash_str(fnv_mix(h, 502UL), s)
      match u {
        Some(un) => hash_str(acc, un)
        None => acc
      }
    }
    EStr(s) => hash_str(fnv_mix(h, 503UL), s)
    EHexStr(s) => hash_str(fnv_mix(h, 504UL), s)
    EBool(b) => fnv_mix(h, if b { 505UL } else { 506UL })
    EMember(base, f) => hash_str(analyze_expr(base, fnv_mix(h, 507UL)), f)
    EIndex(base, idx) => {
      let acc = analyze_expr(base, fnv_mix(h, 508UL))
      match idx {
        Some(ix) => analyze_expr(ix, acc)
        None => acc
      }
    }
    ECall(callee, args) => {
      let mut acc = analyze_expr(callee, fnv_mix(h, 509UL))
      for a in args {
        acc = analyze_expr(a, acc)
      }
      acc
    }
    ECallOpts(callee, opts) => {
      let mut acc = analyze_expr(callee, fnv_mix(h, 510UL))
      for kv in opts {
        acc = hash_str(acc, kv.0)
        acc = analyze_expr(kv.1, acc)
      }
      acc
    }
    EUnary(op, pre, x) =>
      analyze_expr(x, hash_str(fnv_mix(h, if pre { 511UL } else { 512UL }), op))
    EBinary(op, a, b) =>
      analyze_expr(b, analyze_expr(a, hash_str(fnv_mix(h, 513UL), op)))
    ETernary(c, t, f) =>
      analyze_expr(f, analyze_expr(t, analyze_expr(c, fnv_mix(h, 514UL))))
    ETuple(items) => {
      let mut acc = fnv_mix(h, 515UL)
      for it in items {
        match it {
          Some(x) => acc = analyze_expr(x, acc)
          None => acc = fnv_mix(acc, 516UL)
        }
      }
      acc
    }
    ENew(ty) => hash_str(fnv_mix(h, 517UL), canonical_type_sig(ty))
    ETypeExpr(ty) => hash_str(fnv_mix(h, 518UL), canonical_type_sig(ty))
  }
}

///|
fn analyze_stmt(
  st : Stmt,
  h : UInt64,
  asm_count : Ref[Int],
  writes_storage : Ref[Bool],
) -> UInt64 {
  match st {
    SBlock(stmts) => {
      let mut acc = fnv_mix(h, 601UL)
      for s in stmts {
        acc = analyze_stmt(s, acc, asm_count, writes_storage)
      }
      acc
    }
    SUnchecked(stmts) => {
      let mut acc = fnv_mix(h, 602UL)
      for s in stmts {
        acc = analyze_stmt(s, acc, asm_count, writes_storage)
      }
      acc
    }
    SAssembly(flags, yul) => {
      asm_count.val += 1
      let mut acc = fnv_mix(h, 603UL)
      for f in flags {
        acc = hash_str(acc, f)
      }
      analyze_yul(yul, acc, writes_storage)
    }
    SIf(c, t, e) => {
      let mut acc = analyze_stmt(t, analyze_expr(c, fnv_mix(h, 604UL)), asm_count, writes_storage)
      match e {
        Some(el) => acc = analyze_stmt(el, acc, asm_count, writes_storage)
        None => ()
      }
      acc
    }
    SFor(init, cond, post, body) => {
      let mut acc = fnv_mix(h, 605UL)
      match init {
        Some(i) => acc = analyze_stmt(i, acc, asm_count, writes_storage)
        None => ()
      }
      match cond {
        Some(c) => acc = analyze_expr(c, acc)
        None => ()
      }
      match post {
        Some(p) => acc = analyze_expr(p, acc)
        None => ()
      }
      analyze_stmt(body, acc, asm_count, writes_storage)
    }
    SWhile(c, b) =>
      analyze_stmt(b, analyze_expr(c, fnv_mix(h, 606UL)), asm_count, writes_storage)
    SReturn(e) => {
      let acc = fnv_mix(h, 607UL)
      match e {
        Some(x) => analyze_expr(x, acc)
        None => acc
      }
    }
    SEmit(ev, args) => {
      writes_storage.val = true
      let mut acc = hash_str(fnv_mix(h, 608UL), ev)
      for a in args {
        acc = analyze_expr(a, acc)
      }
      acc
    }
    SRevert(err, args) => {
      let mut acc = hash_str(fnv_mix(h, 609UL), err)
      for a in args {
        acc = analyze_expr(a, acc)
      }
      acc
    }
    STry(call_e, _, ok_b, catches) => {
      let mut acc = analyze_expr(call_e, fnv_mix(h, 610UL))
      for s in ok_b {
        acc = analyze_stmt(s, acc, asm_count, writes_storage)
      }
      for ct in catches {
        match ct.err_name {
          Some(en) => acc = hash_str(acc, en)
          None => ()
        }
        for s in ct.body {
          acc = analyze_stmt(s, acc, asm_count, writes_storage)
        }
      }
      acc
    }
    SVarDecl(decls, init) => {
      let mut acc = fnv_mix(h, 611UL + decls.length().to_uint64())
      match init {
        Some(x) => acc = analyze_expr(x, acc)
        None => ()
      }
      acc
    }
    SExpr(e) => analyze_expr(e, fnv_mix(h, 612UL))
    SPlaceholder => fnv_mix(h, 613UL)
    SBreak => fnv_mix(h, 614UL)
    SContinue => fnv_mix(h, 615UL)
  }
}

///|
pub fn analyze_source_unit(unit : SourceUnit) -> SolAnalysis raise SolidityError {
  let mut h = 14695981039346656037UL
  for p in unit.pragmas {
    h = hash_str(h, p)
  }
  for im in unit.imports {
    h = hash_str(h, im)
  }

  let mut total_slots = 0
  let mut total_mappings = 0
  let mut total_payable = 0
  let asm_count : Ref[Int] = { val: 0 }
  let selector_set : @hashset.HashSet[String] = @hashset.HashSet::new()

  for c in unit.contracts {
    h = hash_str(h, c.name)
    let structs : @hashmap.HashMap[String, StructDef] = @hashmap.HashMap::new()
    let vars_seen : @hashset.HashSet[String] = @hashset.HashSet::new()
    let mods_seen : @hashset.HashSet[String] = @hashset.HashSet::new()

    for m in c.members {
      match m {
        CMStruct(st) => structs.set(st.name, st)
        CMModifier(md) => {
          if mods_seen.contains(md.name) {
            raise SolSemanticError("duplicate modifier '" + md.name + "'", md.line)
          }
          mods_seen.insert(md.name)
        }
        _ => ()
      }
    }

    let mut cur_slot_bytes = 0
    let mut contract_slots = 0

    for m in c.members {
      match m {
        CMStateVar(sv) => {
          if vars_seen.contains(sv.name) {
            raise SolSemanticError("duplicate state variable '" + sv.name + "'", sv.line)
          }
          vars_seen.insert(sv.name)
          if sv.ty is TyMapping(_, _, _, _) {
            total_mappings += 1
          }
          if !sv.is_const && !sv.is_immutable {
            let sz = type_byte_size(sv.ty, structs)
            if sz >= 32 {
              if cur_slot_bytes > 0 {
                contract_slots += 1
                cur_slot_bytes = 0
              }
              contract_slots += (sz + 31) / 32
            } else if cur_slot_bytes + sz > 32 {
              contract_slots += 1
              cur_slot_bytes = sz
            } else {
              if cur_slot_bytes == 0 {
                contract_slots += 1
              }
              cur_slot_bytes += sz
            }
          }
          h = hash_str(hash_str(h, sv.name), canonical_type_sig(sv.ty))
          match sv.init {
            Some(e) => h = analyze_expr(e, h)
            None => ()
          }
        }
        CMModifier(md) => {
          h = hash_str(h, md.name)
          let ws : Ref[Bool] = { val: false }
          for st in md.body {
            h = analyze_stmt(st, h, asm_count, ws)
          }
        }
        CMFunction(fn_def) => {
          if fn_def.mutability is MutPayable {
            total_payable += 1
          }
          if fn_def.vis is VisPublic || fn_def.vis is VisExternal {
            let sig = StringBuilder(capacity=48)
            sig.write_string(fn_def.name)
            sig.write_char('(')
            for i = 0; i < fn_def.params.length(); i = i + 1 {
              if i > 0 {
                sig.write_char(',')
              }
              sig.write_string(canonical_type_sig(fn_def.params[i].ty))
            }
            sig.write_char(')')
            let sig_str = sig.to_string()
            selector_set.insert(sig_str)
            h = hash_str(h, sig_str)
          }
          for inv in fn_def.modifiers {
            if c.kind is CKContract && !mods_seen.contains(inv.name) && inv.name != "override" {
              raise SolSemanticError("unknown modifier '" + inv.name + "'", fn_def.line)
            }
            h = hash_str(h, inv.name)
            for a in inv.args {
              h = analyze_expr(a, h)
            }
          }
          match fn_def.body {
            Some(stmts) => {
              let writes_storage : Ref[Bool] = { val: false }
              for st in stmts {
                h = analyze_stmt(st, h, asm_count, writes_storage)
              }
              if fn_def.mutability is MutPure && writes_storage.val {
                raise SolSemanticError("pure function writes storage/emits event", fn_def.line)
              }
            }
            None => ()
          }
        }
        CMEvent(ev) => {
          h = hash_str(h, ev.name)
          for p in ev.params {
            h = hash_str(h, canonical_type_sig(p.ty))
          }
        }
        CMError(er) => {
          h = hash_str(h, er.name)
          for p in er.params {
            h = hash_str(h, canonical_type_sig(p.ty))
          }
        }
        CMStruct(st) => h = hash_str(h, st.name)
        CMEnum(en) => h = hash_str(h, en.name)
        CMUsing(us) => h = hash_str(h, us.lib_name)
      }
    }
    total_slots += contract_slots
  }

  {
    ast_hash: h,
    contracts: unit.contracts.length(),
    state_slots: total_slots,
    mappings: total_mappings,
    payable_fns: total_payable,
    assembly_blocks: asm_count.val,
    selectors: selector_set.length(),
  }
}

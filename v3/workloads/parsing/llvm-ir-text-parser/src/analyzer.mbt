///|
pub struct IrStats {
  mut funcs : Int
  mut decls : Int
  mut blocks : Int
  mut instrs : Int
  mut phi_nodes : Int
  mut phi_incomings : Int
  mut gep_nodes : Int
  mut gep_indices : Int
  mut ssa_defs : Int
  mut resolved_ssas : Int
  mut total_uses : Int
  mut reachable_blocks : Int
  mut cfg_edges : Int
  mut hash : UInt64
}

///|
pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = (h ^ v) * 0x9e3779b97f4a7c15UL
  x = x ^ (x >> 30)
  x * 0xbf58476d1ce4e5b9UL
}

///|
fn hash_str(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_uint64()) * 1099511628211UL
  }
  h
}

///|
fn hash_type(ty : LlvmType) -> UInt64 {
  match ty {
    VoidTy => 1UL
    IntTy(bits) => 0x1000UL + bits.to_uint64()
    FloatTy => 2UL
    DoubleTy => 3UL
    PtrTy => 4UL
    LabelTy => 5UL
    ArrayTy(n, elem) => mix64(0x2000UL + n.to_uint64(), hash_type(elem))
    VecTy(n, elem) => mix64(0x3000UL + n.to_uint64(), hash_type(elem))
    StructTy(packed, fields) => {
      let mut h = if packed { 0x4100UL } else { 0x4000UL }
      for i = 0; i < fields.length(); i = i + 1 {
        h = mix64(h, hash_type(fields[i]))
      }
      h
    }
    NamedStructTy(name) => 0x5000UL ^ hash_str(name)
  }
}

///|
fn hash_operand(op : Operand) -> UInt64 {
  match op {
    SsaRef(v) => mix64(0xA001UL, v.id.to_uint64() ^ hash_str(v.name))
    ConstInt(n) => 0xA002UL ^ n.reinterpret_as_uint64()
    ConstFloat(s) => 0xA003UL ^ hash_str(s)
    ConstBool(b) => if b { 0xA004UL } else { 0xA005UL }
    GlobalRef(g) => 0xA006UL ^ hash_str(g)
    NullPtr => 0xA007UL
    UndefVal => 0xA008UL
    PoisonVal => 0xA009UL
    ZeroInit => 0xA00AUL
    ConstArray(xs) | ConstVec(xs) | ConstStruct(xs) => {
      let mut h = 0xA00CUL
      for i = 0; i < xs.length(); i = i + 1 {
        h = mix64(h, hash_type(xs[i].0) ^ hash_operand(xs[i].1))
      }
      h
    }
  }
}

///|
fn compute_rpo(fn_ctx : LlvmFunction) -> Int {
  if fn_ctx.blocks.length() == 0 {
    return 0
  }
  let visited : @hashset.HashSet[Int] = @hashset.HashSet([], capacity=16)
  let postorder : Array[BasicBlock] = []
  fn dfs(bb : BasicBlock, visited : @hashset.HashSet[Int], postorder : Array[BasicBlock]) -> Unit {
    if visited.contains(bb.id) {
      return
    }
    visited.insert(bb.id)
    for i = 0; i < bb.succs.length(); i = i + 1 {
      dfs(bb.succs[i], visited, postorder)
    }
    postorder.push(bb)
  }
  dfs(fn_ctx.blocks[0], visited, postorder)
  let count = postorder.length()
  for i = 0; i < count; i = i + 1 {
    postorder[count - 1 - i].rpo_index = i
  }
  count
}

///|
pub fn analyze_llvm_module(mod : LlvmModule) -> IrStats {
  let st : IrStats = {
    funcs: 0,
    decls: 0,
    blocks: 0,
    instrs: 0,
    phi_nodes: 0,
    phi_incomings: 0,
    gep_nodes: 0,
    gep_indices: 0,
    ssa_defs: 0,
    resolved_ssas: 0,
    total_uses: 0,
    reachable_blocks: 0,
    cfg_edges: 0,
    hash: mix64(hash_str(mod.source_filename), hash_str(mod.triple)),
  }

  for i = 0; i < mod.type_defs.length(); i = i + 1 {
    let td = mod.type_defs[i]
    st.hash = mix64(st.hash, hash_str(td.name) ^ hash_type(td.ty))
  }
  for i = 0; i < mod.globals.length(); i = i + 1 {
    let g = mod.globals[i]
    st.hash = mix64(st.hash, hash_str(g.name) ^ hash_type(g.ty))
  }

  for fi = 0; fi < mod.functions.length(); fi = fi + 1 {
    let f = mod.functions[fi]
    if f.is_decl {
      st.decls += 1
      st.hash = mix64(st.hash, hash_str(f.name) ^ hash_type(f.ret_ty))
      continue
    }
    st.funcs += 1
    st.reachable_blocks += compute_rpo(f)

    for ssa in f.ssa_map.values() {
      st.ssa_defs += 1
      if ssa.is_resolved {
        st.resolved_ssas += 1
      }
      st.total_uses += ssa.uses
      st.hash = mix64(
        st.hash,
        ssa.id.to_uint64() ^ (ssa.uses.to_uint64() << 16) ^ hash_type(ssa.ty),
      )
    }

    for bi = 0; bi < f.blocks.length(); bi = bi + 1 {
      let bb = f.blocks[bi]
      st.blocks += 1
      st.cfg_edges += bb.succs.length()
      st.hash = mix64(
        st.hash,
        hash_str(bb.name) ^ bb.rpo_index.to_uint64() ^ (bb.preds.length().to_uint64() << 8),
      )

      for ii = 0; ii < bb.instrs.length(); ii = ii + 1 {
        let ins = bb.instrs[ii]
        st.instrs += 1
        let mut ih = ins.uid.to_uint64()
        match ins.op {
          OpAlloca(ty, al) => ih = mix64(ih, hash_type(ty) ^ al.to_uint64())
          OpLoad(ty, ptr, al) =>
            ih = mix64(ih, hash_type(ty) ^ hash_operand(ptr) ^ al.to_uint64())
          OpStore(ty, v, p, al) =>
            ih = mix64(
              ih,
              hash_type(ty) ^ hash_operand(v) ^ hash_operand(p) ^ al.to_uint64(),
            )
          OpBin(name, ty, l, r, fl) =>
            ih = mix64(
              ih,
              hash_str(name) ^
              hash_type(ty) ^
              hash_operand(l) ^
              hash_operand(r) ^
              fl.to_uint64(),
            )
          OpICmp(p, ty, l, r) | OpFCmp(p, ty, l, r) =>
            ih = mix64(
              ih,
              hash_str(p) ^ hash_type(ty) ^ hash_operand(l) ^ hash_operand(r),
            )
          OpCast(opn, ft, v, tt) =>
            ih = mix64(
              ih,
              hash_str(opn) ^ hash_type(ft) ^ hash_operand(v) ^ hash_type(tt),
            )
          OpSelect(ty, c, t, fv) =>
            ih = mix64(
              ih,
              hash_type(ty) ^
              hash_operand(c) ^
              hash_operand(t) ^
              hash_operand(fv),
            )
          OpPhi(ty, incomings) => {
            st.phi_nodes += 1
            st.phi_incomings += incomings.length()
            ih = mix64(ih, hash_type(ty))
            for k = 0; k < incomings.length(); k = k + 1 {
              let inc = incomings[k]
              ih = mix64(ih, hash_operand(inc.val) ^ hash_str(inc.bb.name))
            }
          }
          OpGep(inb, bty, ptr, idxs) => {
            st.gep_nodes += 1
            st.gep_indices += idxs.length()
            ih = mix64(
              ih,
              (if inb { 1UL } else { 0UL }) ^
              hash_type(bty) ^
              hash_operand(ptr),
            )
            for k = 0; k < idxs.length(); k = k + 1 {
              ih = mix64(ih, hash_type(idxs[k].0) ^ hash_operand(idxs[k].1))
            }
          }
          OpCall(tail, rty, callee, args) => {
            ih = mix64(
              ih,
              (if tail { 0x7A11UL } else { 0UL }) ^
              hash_type(rty) ^
              hash_str(callee),
            )
            for k = 0; k < args.length(); k = k + 1 {
              ih = mix64(ih, hash_type(args[k].0) ^ hash_operand(args[k].1))
            }
          }
          OpExtractValue(ty, v, idxs) => {
            ih = mix64(ih, hash_type(ty) ^ hash_operand(v))
            for k = 0; k < idxs.length(); k = k + 1 {
              ih = mix64(ih, idxs[k].to_uint64())
            }
          }
          OpInsertValue(ty, sv, ety, ev, idxs) => {
            ih = mix64(
              ih,
              hash_type(ty) ^ hash_operand(sv) ^ hash_type(ety) ^ hash_operand(ev),
            )
            for k = 0; k < idxs.length(); k = k + 1 {
              ih = mix64(ih, idxs[k].to_uint64())
            }
          }
          OpExtractElem(vty, v, idx) =>
            ih = mix64(ih, hash_type(vty) ^ hash_operand(v) ^ hash_operand(idx))
          OpInsertElem(vty, v, val, idx) =>
            ih = mix64(
              ih,
              hash_type(vty) ^
              hash_operand(v) ^
              hash_operand(val) ^
              hash_operand(idx),
            )
          OpShuffleVec(vty, v1, v2, m) =>
            ih = mix64(
              ih,
              hash_type(vty) ^
              hash_operand(v1) ^
              hash_operand(v2) ^
              hash_operand(m),
            )
          OpBrUncond(t) => ih = mix64(ih, hash_str(t.name))
          OpBrCond(c, t, fv) =>
            ih = mix64(
              ih,
              hash_operand(c) ^ hash_str(t.name) ^ hash_str(fv.name),
            )
          OpSwitch(ty, v, def_b, cases) => {
            ih = mix64(ih, hash_type(ty) ^ hash_operand(v) ^ hash_str(def_b.name))
            for k = 0; k < cases.length(); k = k + 1 {
              ih = mix64(
                ih,
                hash_operand(cases[k].val) ^ hash_str(cases[k].target.name),
              )
            }
          }
          OpRetVoid => ih = mix64(ih, 0x9991UL)
          OpRetVal(ty, v) => ih = mix64(ih, hash_type(ty) ^ hash_operand(v))
          OpUnreachable => ih = mix64(ih, 0x9999UL)
        }
        st.hash = mix64(st.hash, ih)
      }
    }
  }
  st
}

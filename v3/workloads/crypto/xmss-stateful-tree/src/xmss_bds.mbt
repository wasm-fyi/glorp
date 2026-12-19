///|
/// WasmGC BDS (Buchmann-Dahmen-Szydlo) treehash traversal & XMSS-SHA2_10_256
/// stateful signature/verification engine.
pub let bds_k : Int = 2

///|
pub struct StackNode {
  node : FixedArray[Byte]
  height : Int
}

///|
pub struct TreeHashInst {
  h : Int
  mut next_idx : Int
  mut stack_usage : Int
  mut completed : Bool
  node : FixedArray[Byte]
}

///|
pub struct BdsState {
  stack : Array[StackNode]
  auth : Array[FixedArray[Byte]]
  keep : Array[FixedArray[Byte]]
  treehash : Array[TreeHashInst]
  retain : Array[FixedArray[Byte]]
}

///|
pub struct XmssSk {
  mut idx : Int
  sk_seed : FixedArray[Byte]
  sk_prf : FixedArray[Byte]
  pub_seed : FixedArray[Byte]
  root : FixedArray[Byte]
  bds : BdsState
}

///|
pub struct XmssPk {
  pub_seed : FixedArray[Byte]
  root : FixedArray[Byte]
}

///|
pub struct XmssSig {
  idx : Int
  r_bytes : FixedArray[Byte]
  wots_sig : FixedArray[Byte]
  auth_path : Array[FixedArray[Byte]]
}

///|
fn clone32(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let dst = FixedArray::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 {
    dst[i] = src[i]
  }
  dst
}

///|
fn empty32() -> FixedArray[Byte] {
  FixedArray::make(32, b'\x00')
}

///|
fn xmss_h_msg(
  r_bytes : FixedArray[Byte],
  root : FixedArray[Byte],
  idx : Int,
  msg : Array[Byte],
) -> FixedArray[Byte] {
  let buf : Array[Byte] = Array::make(128 + msg.length(), b'\x00')
  buf[31] = b'\x02'
  for i = 0; i < 32; i = i + 1 {
    buf[32 + i] = r_bytes[i]
    buf[64 + i] = root[i]
  }
  // 32-byte big-endian idx in buf[96..128]
  buf[124] = ((idx >> 24) & 0xff).to_byte()
  buf[125] = ((idx >> 16) & 0xff).to_byte()
  buf[126] = ((idx >> 8) & 0xff).to_byte()
  buf[127] = (idx & 0xff).to_byte()
  for i = 0; i < msg.length(); i = i + 1 {
    buf[128 + i] = msg[i]
  }
  sha256_bytes(buf)
}

///|
/// Initializes BDS state + computes XMSS root across all 2^10 = 1024 leaves.
pub fn xmss_keygen_bds(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  sk_seed : FixedArray[Byte],
  sk_prf : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
) -> (XmssSk, XmssPk) {
  let auth : Array[FixedArray[Byte]] = []
  let keep : Array[FixedArray[Byte]] = []
  for _i = 0; _i < xmss_h; _i = _i + 1 {
    auth.push(empty32())
    keep.push(empty32())
  }
  let treehash : Array[TreeHashInst] = []
  for h = 0; h < xmss_h - bds_k; h = h + 1 {
    treehash.push({
      h,
      next_idx: 0,
      stack_usage: 0,
      completed: true,
      node: empty32(),
    })
  }
  let retain_cnt = (1 << bds_k) - bds_k - 1
  let retain : Array[FixedArray[Byte]] = []
  for _i = 0; _i < retain_cnt; _i = _i + 1 {
    retain.push(empty32())
  }

  let init_stack : Array[StackNode] = []
  let hash_adrs = Adrs::new()
  hash_adrs.set_type(2U)

  for idx = 0; idx < xmss_leaves; idx = idx + 1 {
    let mut cur = empty32()
    gen_leaf_wots(ctx, sc, sk_seed, pub_seed, idx, cur, 0)
    let mut cur_h = 0
    let mut cur_idx = idx

    // Check if cur is an initial auth or retain or treehash node at height 0
    while init_stack.length() > 0 && init_stack[init_stack.length() - 1].height == cur_h {
      // Capture right child before combining if this is leaf 0's auth sibling
      if cur_idx == 1 {
        auth[cur_h] = clone32(cur)
      }
      if cur_h < xmss_h - bds_k && cur_idx == 3 {
        let th = treehash[cur_h]
        for k = 0; k < 32; k = k + 1 { th.node[k] = cur[k] }
        th.completed = true
        th.stack_usage = 0
        th.next_idx = 4 * (1 << cur_h)
      }
      if cur_h >= xmss_h - bds_k && cur_h < xmss_h - 1 && cur_idx >= 3 && ((cur_idx - 3) % 2 == 0) {
        // Retain nodes for top levels h-k..h-2
        let row_offset = (1 << (xmss_h - 1 - cur_h)) - 1
        let pos = cur_idx - 3
        let r_idx = row_offset - 1 + (pos >> 1)
        if r_idx >= 0 && r_idx < retain.length() {
          retain[r_idx] = clone32(cur)
        }
      }

      let left = init_stack.pop().unwrap()
      if left.height == cur_h && (cur_idx - 1) == 0 && cur_h == 0 {
        ()
      }
      let parent_idx = cur_idx >> 1
      hash_adrs.set_tree_height(cur_h.reinterpret_as_uint())
      hash_adrs.set_tree_index(parent_idx.reinterpret_as_uint())
      let parent = empty32()
      rand_hash(
        ctx,
        left.node, 0,
        cur, 0,
        pub_seed,
        hash_adrs,
        sc.k0, sc.m0, sc.m1,
        parent, 0,
      )
      cur = parent
      cur_h += 1
      cur_idx = parent_idx
    }

    if cur_idx == 1 && cur_h < xmss_h {
      auth[cur_h] = clone32(cur)
    }
    if cur_h < xmss_h - bds_k && cur_idx == 3 {
      let th = treehash[cur_h]
      for k = 0; k < 32; k = k + 1 { th.node[k] = cur[k] }
      th.completed = true
      th.stack_usage = 0
      th.next_idx = 4 * (1 << cur_h)
    }
    if cur_h >= xmss_h - bds_k && cur_h < xmss_h - 1 && cur_idx >= 3 && (cur_idx & 1) == 1 {
      let base = (1 << (xmss_h - 1 - cur_h)) - 2
      let r_idx = base + ((cur_idx - 3) >> 1)
      if r_idx >= 0 && r_idx < retain.length() {
        retain[r_idx] = clone32(cur)
      }
    }

    init_stack.push({ node: cur, height: cur_h })
  }

  let root = clone32(init_stack[0].node)
  let bds : BdsState = { stack: [], auth, keep, treehash, retain }
  let sk : XmssSk = {
    idx: 0,
    sk_seed: clone32(sk_seed),
    sk_prf: clone32(sk_prf),
    pub_seed: clone32(pub_seed),
    root: clone32(root),
    bds,
  }
  let pk : XmssPk = { pub_seed: clone32(pub_seed), root }
  (sk, pk)
}

///|
fn treehash_min_height(bds : BdsState, idx : Int) -> Int {
  let inst = bds.treehash[idx]
  if inst.stack_usage == 0 {
    return inst.h
  }
  let mut min_h = inst.h
  let start = bds.stack.length() - inst.stack_usage
  for i = start; i < bds.stack.length(); i = i + 1 {
    if bds.stack[i].height < min_h {
      min_h = bds.stack[i].height
    }
  }
  min_h
}

///|
fn treehash_update(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  bds : BdsState,
  inst_idx : Int,
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
) -> Unit {
  let inst = bds.treehash[inst_idx]
  let mut cur = empty32()
  gen_leaf_wots(ctx, sc, sk_seed, pub_seed, inst.next_idx, cur, 0)
  let mut cur_h = 0
  let mut cur_idx = inst.next_idx
  inst.next_idx += 1
  inst.stack_usage += 1

  let hash_adrs = Adrs::new()
  hash_adrs.set_type(2U)

  while inst.stack_usage > 1 && bds.stack[bds.stack.length() - 1].height == cur_h {
    let left = bds.stack.pop().unwrap()
    inst.stack_usage -= 1
    let parent_idx = cur_idx >> 1
    hash_adrs.set_tree_height(cur_h.reinterpret_as_uint())
    hash_adrs.set_tree_index(parent_idx.reinterpret_as_uint())
    let parent = empty32()
    rand_hash(
      ctx,
      left.node, 0,
      cur, 0,
      pub_seed,
      hash_adrs,
      sc.k0, sc.m0, sc.m1,
      parent, 0,
    )
    cur = parent
    cur_h += 1
    cur_idx = parent_idx
  }

  if cur_h == inst.h {
    for k = 0; k < 32; k = k + 1 {
      inst.node[k] = cur[k]
    }
    inst.stack_usage -= 1
    inst.completed = true
  } else {
    bds.stack.push({ node: cur, height: cur_h })
  }
}

///|
fn bds_round(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  bds : BdsState,
  leaf_idx : Int,
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
) -> Unit {
  let mut tau = xmss_h
  for i = 0; i < xmss_h; i = i + 1 {
    if ((leaf_idx >> i) & 1) == 0 {
      tau = i
      break
    }
  }
  if tau >= xmss_h {
    return
  }

  if tau > 0 {
    // Save auth[tau - 1] before overwriting? No: save auth[tau] if bit (tau+1) is 0
  }
  if ((leaf_idx >> (tau + 1)) & 1) == 0 && tau < xmss_h - 1 {
    bds.keep[tau] = clone32(bds.auth[tau])
  }

  if tau == 0 {
    gen_leaf_wots(ctx, sc, sk_seed, pub_seed, leaf_idx, bds.auth[0], 0)
  } else {
    let hash_adrs = Adrs::new()
    hash_adrs.set_type(2U)
    hash_adrs.set_tree_height((tau - 1).reinterpret_as_uint())
    hash_adrs.set_tree_index((leaf_idx >> tau).reinterpret_as_uint())
    rand_hash(
      ctx,
      bds.auth[tau - 1], 0,
      bds.keep[tau - 1], 0,
      pub_seed,
      hash_adrs,
      sc.k0, sc.m0, sc.m1,
      bds.auth[tau], 0,
    )
    for j = 0; j < tau; j = j + 1 {
      if j < xmss_h - bds_k {
        bds.auth[j] = clone32(bds.treehash[j].node)
      } else {
        let base = (1 << (xmss_h - 1 - j)) - 2
        let offset = (leaf_idx >> j) - 3
        let r_idx = base + (offset >> 1)
        if r_idx >= 0 && r_idx < bds.retain.length() {
          bds.auth[j] = clone32(bds.retain[r_idx])
        }
      }
    }
    for j = 0; j < (if tau < xmss_h - bds_k { tau } else { xmss_h - bds_k }); j = j + 1 {
      let start_idx = leaf_idx + 1 + 3 * (1 << j)
      if start_idx < xmss_leaves {
        let th = bds.treehash[j]
        th.next_idx = start_idx
        th.completed = false
        th.stack_usage = 0
      }
    }
  }
}

///|
fn bds_treehash_updates(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  bds : BdsState,
  updates : Int,
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
) -> Unit {
  for _u = 0; _u < updates; _u = _u + 1 {
    let mut lowest = xmss_h
    let mut target = -1
    for i = 0; i < xmss_h - bds_k; i = i + 1 {
      if !bds.treehash[i].completed {
        let mh = treehash_min_height(bds, i)
        if mh < lowest {
          lowest = mh
          target = i
        }
      }
    }
    if target < 0 {
      break
    }
    treehash_update(ctx, sc, bds, target, sk_seed, pub_seed)
  }
}

///|
pub fn xmss_sign(ctx : Sha256Ctx, sc : WotsScratch, sk : XmssSk, msg : Array[Byte]) -> XmssSig? {
  if sk.idx >= xmss_leaves {
    return None
  }
  let leaf_idx = sk.idx
  let idx_adrs = Adrs::new()
  idx_adrs.set_type(0U)
  idx_adrs.set_ots(leaf_idx.reinterpret_as_uint())
  let r_bytes = empty32()
  xmss_prf(ctx, sk.sk_prf, idx_adrs, r_bytes, 0)

  let msg_hash = xmss_h_msg(r_bytes, sk.root, leaf_idx, msg)
  let wots_sig = wots_sign(ctx, sc, msg_hash, sk.sk_seed, sk.pub_seed, leaf_idx)
  let auth_path : Array[FixedArray[Byte]] = []
  for i = 0; i < xmss_h; i = i + 1 {
    auth_path.push(clone32(sk.bds.auth[i]))
  }

  // Advance BDS state to leaf_idx + 1 in O(h)
  if leaf_idx + 1 < xmss_leaves {
    bds_round(ctx, sc, sk.bds, leaf_idx, sk.sk_seed, sk.pub_seed)
    bds_treehash_updates(ctx, sc, sk.bds, (xmss_h - bds_k) / 2, sk.sk_seed, sk.pub_seed)
  }
  sk.idx += 1
  Some({ idx: leaf_idx, r_bytes, wots_sig, auth_path })
}

///|
pub fn xmss_verify(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  pk : XmssPk,
  msg : Array[Byte],
  sig : XmssSig,
) -> Bool {
  if sig.idx < 0 || sig.idx >= xmss_leaves || sig.auth_path.length() != xmss_h {
    return false
  }
  let msg_hash = xmss_h_msg(sig.r_bytes, pk.root, sig.idx, msg)
  let wots_pk = wots_pk_from_sig(ctx, sc, sig.wots_sig, msg_hash, pk.pub_seed, sig.idx)
  let l_adrs = Adrs::new()
  l_adrs.set_type(1U)
  l_adrs.set_ltree(sig.idx.reinterpret_as_uint())
  let mut node = empty32()
  ltree_compress(ctx, sc, wots_pk, pk.pub_seed, l_adrs, node, 0)

  let h_adrs = Adrs::new()
  h_adrs.set_type(2U)
  let mut cur_idx = sig.idx
  for h = 0; h < xmss_h; h = h + 1 {
    let parent_idx = cur_idx >> 1
    h_adrs.set_tree_height(h.reinterpret_as_uint())
    h_adrs.set_tree_index(parent_idx.reinterpret_as_uint())
    let next = empty32()
    if (cur_idx & 1) == 0 {
      rand_hash(ctx, node, 0, sig.auth_path[h], 0, pk.pub_seed, h_adrs, sc.k0, sc.m0, sc.m1, next, 0)
    } else {
      rand_hash(ctx, sig.auth_path[h], 0, node, 0, pk.pub_seed, h_adrs, sc.k0, sc.m0, sc.m1, next, 0)
    }
    node = next
    cur_idx = parent_idx
  }

  for i = 0; i < 32; i = i + 1 {
    if node[i] != pk.root[i] {
      return false
    }
  }
  true
}

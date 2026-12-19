// Structural JSON tree diff, inverse patch synthesis, and atomic rollback transaction engine

pub enum PathSeg {
  Key(String)
  Idx(Int)
}

pub enum PatchOp {
  AddKey(Array[PathSeg], CfgNode)
  DelKey(Array[PathSeg], CfgNode)
  SetKey(Array[PathSeg], CfgNode, CfgNode) // path, old, new
  InsertArr(Array[PathSeg], Int, CfgNode)
  RemoveArr(Array[PathSeg], Int, CfgNode)
  SetArr(Array[PathSeg], Int, CfgNode, CfgNode) // path, idx, old, new
  ReplaceRoot(CfgNode, CfgNode)
}

fn clone_path(p : Array[PathSeg]) -> Array[PathSeg] {
  let out : Array[PathSeg] = []
  for i = 0; i < p.length(); i = i + 1 {
    out.push(p[i])
  }
  out
}

fn push_seg(p : Array[PathSeg], seg : PathSeg) -> Array[PathSeg] {
  let out = clone_path(p)
  out.push(seg)
  out
}

fn diff_recursive(
  a : CfgNode,
  b : CfgNode,
  path : Array[PathSeg],
  ops : Array[PatchOp],
) -> Unit {
  if a.equals(b) {
    return
  }
  match (a, b) {
    (CfgObj(xs), CfgObj(ys)) => {
      // Sorted merge-walk over keys
      let mut i = 0
      let mut j = 0
      while i < xs.length() && j < ys.length() {
        let (kx, vx) = xs[i]
        let (ky, vy) = ys[j]
        if kx == ky {
          if !vx.equals(vy) {
            match (vx, vy) {
              (CfgObj(_), CfgObj(_)) | (CfgArr(_), CfgArr(_)) =>
                diff_recursive(vx, vy, push_seg(path, Key(kx)), ops)
              _ => ops.push(SetKey(push_seg(path, Key(kx)), vx.clone_node(), vy.clone_node()))
            }
          }
          i = i + 1
          j = j + 1
        } else if kx < ky {
          ops.push(DelKey(push_seg(path, Key(kx)), vx.clone_node()))
          i = i + 1
        } else {
          ops.push(AddKey(push_seg(path, Key(ky)), vy.clone_node()))
          j = j + 1
        }
      }
      while i < xs.length() {
        let (kx, vx) = xs[i]
        ops.push(DelKey(push_seg(path, Key(kx)), vx.clone_node()))
        i = i + 1
      }
      while j < ys.length() {
        let (ky, vy) = ys[j]
        ops.push(AddKey(push_seg(path, Key(ky)), vy.clone_node()))
        j = j + 1
      }
    }
    (CfgArr(xs), CfgArr(ys)) => {
      // Common prefix + suffix minimization + elementwise structural diff
      let mut prefix = 0
      let min_len = if xs.length() < ys.length() { xs.length() } else { ys.length() }
      while prefix < min_len && xs[prefix].equals(ys[prefix]) {
        prefix = prefix + 1
      }
      let mut x_end = xs.length()
      let mut y_end = ys.length()
      while x_end > prefix && y_end > prefix && xs[x_end - 1].equals(ys[y_end - 1]) {
        x_end = x_end - 1
        y_end = y_end - 1
      }
      let mut idx = prefix
      while idx < x_end && idx < y_end {
        let vx = xs[idx]
        let vy = ys[idx]
        if !vx.equals(vy) {
          match (vx, vy) {
            (CfgObj(_), CfgObj(_)) | (CfgArr(_), CfgArr(_)) =>
              diff_recursive(vx, vy, push_seg(path, Idx(idx)), ops)
            _ => ops.push(SetArr(clone_path(path), idx, vx.clone_node(), vy.clone_node()))
          }
        }
        idx = idx + 1
      }
      // Remove extra tail elements from x_end-1 down to y_end (reverse index order keeps indices valid)
      let mut rx = x_end - 1
      while rx >= y_end {
        ops.push(RemoveArr(clone_path(path), rx, xs[rx].clone_node()))
        rx = rx - 1
      }
      // Insert new elements from x_end up to y_end-1
      let mut iy = x_end
      while iy < y_end {
        ops.push(InsertArr(clone_path(path), iy, ys[iy].clone_node()))
        iy = iy + 1
      }
    }
    _ =>
      if path.length() == 0 {
        ops.push(ReplaceRoot(a.clone_node(), b.clone_node()))
      } else {
        // Handled by parent SetKey/SetArr
        ()
      }
  }
}

pub fn compute_diff(a : CfgNode, b : CfgNode) -> Array[PatchOp] {
  let ops : Array[PatchOp] = []
  diff_recursive(a, b, [], ops)
  ops
}

pub fn invert_patch(ops : Array[PatchOp]) -> Array[PatchOp] {
  let inv : Array[PatchOp] = []
  let mut i = ops.length() - 1
  while i >= 0 {
    let op = ops[i]
    let rev = match op {
      AddKey(p, v) => DelKey(clone_path(p), v.clone_node())
      DelKey(p, v) => AddKey(clone_path(p), v.clone_node())
      SetKey(p, old_v, new_v) => SetKey(clone_path(p), new_v.clone_node(), old_v.clone_node())
      InsertArr(p, idx, v) => RemoveArr(clone_path(p), idx, v.clone_node())
      RemoveArr(p, idx, v) => InsertArr(clone_path(p), idx, v.clone_node())
      SetArr(p, idx, old_v, new_v) => SetArr(clone_path(p), idx, new_v.clone_node(), old_v.clone_node())
      ReplaceRoot(old_v, new_v) => ReplaceRoot(new_v.clone_node(), old_v.clone_node())
    }
    inv.push(rev)
    i = i - 1
  }
  inv
}

fn upsert_sorted_key(entries : Array[(String, CfgNode)], key : String, val : CfgNode) -> Array[(String, CfgNode)] {
  let out : Array[(String, CfgNode)] = []
  let mut inserted = false
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    if k == key {
      out.push((key, val))
      inserted = true
    } else {
      if !inserted && key < k {
        out.push((key, val))
        inserted = true
      }
      out.push((k, v))
    }
  }
  if !inserted {
    out.push((key, val))
  }
  out
}

fn remove_sorted_key(entries : Array[(String, CfgNode)], key : String) -> Array[(String, CfgNode)] {
  let out : Array[(String, CfgNode)] = []
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    if k != key {
      out.push((k, v))
    }
  }
  out
}

fn set_at_path(
  node : CfgNode,
  path : Array[PathSeg],
  depth : Int,
  op_kind : Int, // 0 = set/add key, 1 = del key, 2 = insert arr, 3 = remove arr, 4 = set arr
  arr_idx : Int,
  payload : CfgNode,
) -> CfgNode {
  if depth == path.length() {
    match node {
      CfgArr(xs) => {
        let out : Array[CfgNode] = []
        if op_kind == 2 {
          for i = 0; i < xs.length(); i = i + 1 {
            if i == arr_idx {
              out.push(payload)
            }
            out.push(xs[i])
          }
          if arr_idx >= xs.length() {
            out.push(payload)
          }
        } else if op_kind == 3 {
          for i = 0; i < xs.length(); i = i + 1 {
            if i != arr_idx {
              out.push(xs[i])
            }
          }
        } else if op_kind == 4 {
          for i = 0; i < xs.length(); i = i + 1 {
            if i == arr_idx {
              out.push(payload)
            } else {
              out.push(xs[i])
            }
          }
        } else {
          return node
        }
        return CfgArr(out)
      }
      _ => return node
    }
  }
  if depth + 1 == path.length() && (op_kind == 0 || op_kind == 1) {
    match (node, path[depth]) {
      (CfgObj(entries), Key(k)) =>
        if op_kind == 0 {
          return CfgObj(upsert_sorted_key(entries, k, payload))
        } else {
          return CfgObj(remove_sorted_key(entries, k))
        }
      _ => return node
    }
  }
  match (node, path[depth]) {
    (CfgObj(entries), Key(k)) => {
      let out : Array[(String, CfgNode)] = []
      for i = 0; i < entries.length(); i = i + 1 {
        let (ek, ev) = entries[i]
        if ek == k {
          out.push((ek, set_at_path(ev, path, depth + 1, op_kind, arr_idx, payload)))
        } else {
          out.push((ek, ev))
        }
      }
      CfgObj(out)
    }
    (CfgArr(xs), Idx(idx)) => {
      let out : Array[CfgNode] = []
      for i = 0; i < xs.length(); i = i + 1 {
        if i == idx {
          out.push(set_at_path(xs[i], path, depth + 1, op_kind, arr_idx, payload))
        } else {
          out.push(xs[i])
        }
      }
      CfgArr(out)
    }
    _ => node
  }
}

pub fn apply_patch(root : CfgNode, ops : Array[PatchOp]) -> CfgNode {
  let mut cur = root.clone_node()
  for i = 0; i < ops.length(); i = i + 1 {
    cur = match ops[i] {
      AddKey(p, v) => set_at_path(cur, p, 0, 0, 0, v.clone_node())
      DelKey(p, _) => set_at_path(cur, p, 0, 1, 0, CfgNull)
      SetKey(p, _, new_v) => set_at_path(cur, p, 0, 0, 0, new_v.clone_node())
      InsertArr(p, idx, v) => set_at_path(cur, p, 0, 2, idx, v.clone_node())
      RemoveArr(p, idx, _) => set_at_path(cur, p, 0, 3, idx, CfgNull)
      SetArr(p, idx, _, new_v) => set_at_path(cur, p, 0, 4, idx, new_v.clone_node())
      ReplaceRoot(_, new_v) => new_v.clone_node()
    }
  }
  cur
}

pub struct TxOutcome {
  committed : Bool
  final_tree : CfgNode
  forward_ops : Int
  rollback_ops : Int
}

pub fn apply_transactional(current : CfgNode, target : CfgNode) -> TxOutcome {
  let ops = compute_diff(current, target)
  let next_tree = apply_patch(current, ops)
  match validate_pop_schema(next_tree) {
    Valid => {
      if !next_tree.equals(target) {
        abort("forward patch did not converge to target")
      }
      { committed: true, final_tree: next_tree, forward_ops: ops.length(), rollback_ops: 0 }
    }
    SchemaViolation(_) => {
      let inv = invert_patch(ops)
      let rolled_back = apply_patch(next_tree, inv)
      if !rolled_back.equals(current) {
        abort("atomic rollback failed to restore pre-commit snapshot")
      }
      {
        committed: false,
        final_tree: rolled_back,
        forward_ops: ops.length(),
        rollback_ops: inv.length(),
      }
    }
  }
}

pub fn hash_patch_ops(h : UInt64, ops : Array[PatchOp]) -> UInt64 {
  let mut acc = mix64(h, ops.length().to_uint64())
  for i = 0; i < ops.length(); i = i + 1 {
    let tag : UInt64 = match ops[i] {
      AddKey(p, v) => {
        acc = hash_path(acc, p)
        acc = hash_tree(acc, v)
        1UL
      }
      DelKey(p, v) => {
        acc = hash_path(acc, p)
        acc = hash_tree(acc, v)
        2UL
      }
      SetKey(p, o, n) => {
        acc = hash_path(acc, p)
        acc = hash_tree(acc, o)
        acc = hash_tree(acc, n)
        3UL
      }
      InsertArr(p, idx, v) => {
        acc = hash_path(acc, p)
        acc = mix64(acc, idx.to_uint64())
        acc = hash_tree(acc, v)
        4UL
      }
      RemoveArr(p, idx, v) => {
        acc = hash_path(acc, p)
        acc = mix64(acc, idx.to_uint64())
        acc = hash_tree(acc, v)
        5UL
      }
      SetArr(p, idx, o, n) => {
        acc = hash_path(acc, p)
        acc = mix64(acc, idx.to_uint64())
        acc = hash_tree(acc, o)
        acc = hash_tree(acc, n)
        6UL
      }
      ReplaceRoot(o, n) => {
        acc = hash_tree(acc, o)
        acc = hash_tree(acc, n)
        7UL
      }
    }
    acc = mix64(acc, tag)
  }
  acc
}

fn hash_path(h : UInt64, p : Array[PathSeg]) -> UInt64 {
  let mut acc = mix64(h, p.length().to_uint64())
  for i = 0; i < p.length(); i = i + 1 {
    match p[i] {
      Key(k) => acc = hash_str(mix64(acc, 0xA1UL), k)
      Idx(idx) => acc = mix64(mix64(acc, 0xB2UL), idx.to_uint64())
    }
  }
  acc
}

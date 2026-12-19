fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

fn build_synthetic_hierarchy(seed_in : UInt64, depth : Int, id_counter : Ref[Int]) -> TreeNode {
  let id = id_counter.val
  id_counter.val = id + 1
  if depth <= 0 {
    let s = xorshift64(seed_in + id.to_uint64() * 0x9E3779B97F4A7C15UL)
    // Skewed power-law-like weights in [12, 1200]
    let base = ((s & 0x3FFUL).to_int() + 10).to_double()
    let mult = if (s & 15UL) == 0UL { 6.5 } else if (s & 3UL) == 0UL { 2.4 } else { 1.0 }
    return new_leaf(id, base * mult)
  }
  let s = xorshift64(seed_in + id.to_uint64() * 0xBF58476D1CE4E5B9UL)
  let fanout = 4 + (s % 5UL).to_int()
  let children : Array[TreeNode] = []
  for i = 0; i < fanout; i = i + 1 {
    let child_seed = xorshift64(s ^ (i.to_uint64() * 0x94D049BB133111EBUL))
    let child_depth = if depth > 1 && (i % 3 != 2) { depth - 1 } else { 0 }
    children.push(build_synthetic_hierarchy(child_seed, child_depth, id_counter))
  }
  new_branch(id, children)
}

fn collect_and_hash(node : TreeNode, parent : Rect, h : Ref[UInt64], leaf_count : Ref[Int]) -> Bool {
  let r = node.rect
  if r.w < 0.0 || r.h < 0.0 {
    return false
  }
  if r.x < parent.x - 1.0e-5 || r.y < parent.y - 1.0e-5 ||
     r.x + r.w > parent.x + parent.w + 1.0e-5 ||
     r.y + r.h > parent.y + parent.h + 1.0e-5 {
    return false
  }
  if node.children.length() == 0 {
    leaf_count.val = leaf_count.val + 1
    let qx = (r.x * 1000.0).to_int64().reinterpret_as_uint64()
    let qy = (r.y * 1000.0).to_int64().reinterpret_as_uint64()
    let qw = (r.w * 1000.0).to_int64().reinterpret_as_uint64()
    let qh = (r.h * 1000.0).to_int64().reinterpret_as_uint64()
    let aspect = if r.w > r.h {
      if r.h > 1.0e-9 { r.w / r.h } else { 1000.0 }
    } else {
      if r.w > 1.0e-9 { r.h / r.w } else { 1000.0 }
    }
    let qa = (aspect * 1000.0).to_int64().reinterpret_as_uint64()
    let mut x = h.val
    x = fnv1a_u64(x, node.id.to_uint64())
    x = fnv1a_u64(x, qx)
    x = fnv1a_u64(x, qy)
    x = fnv1a_u64(x, qw)
    x = fnv1a_u64(x, qh)
    x = fnv1a_u64(x, qa)
    h.val = x
    return true
  }
  for i = 0; i < node.children.length(); i = i + 1 {
    if !collect_and_hash(node.children[i], r, h, leaf_count) {
      return false
    }
  }
  true
}

pub fn benchmark() -> UInt64 {
  let h : Ref[UInt64] = { val: 14695981039346656037UL }
  let total_leaves : Ref[Int] = { val: 0 }

  let configs : Array[(UInt64, Double, Double, Double)] = [
    (0x243F6A8885A308D3UL, 1920.0, 1080.0, 6.0),
    (0x13198A2E03707344UL, 1024.0, 768.0, 4.0),
    (0xA4093822299F31D0UL, 800.0, 1200.0, 5.0)
  ]

  for c = 0; c < configs.length(); c = c + 1 {
    let (seed, w, ht, pad) = configs[c]
    let id_counter : Ref[Int] = { val: 1 }
    let root = build_synthetic_hierarchy(seed, 3, id_counter)
    let _ = compute_weights(root)
    let root_box : Rect = { x: 0.0, y: 0.0, w, h: ht }
    layout_treemap(root, root_box, pad)
    if !collect_and_hash(root, root_box, h, total_leaves) {
      return 0xDEAD0001UL | c.to_uint64()
    }
  }

  h.val = fnv1a_u64(h.val, total_leaves.val.to_uint64())
  h.val
}

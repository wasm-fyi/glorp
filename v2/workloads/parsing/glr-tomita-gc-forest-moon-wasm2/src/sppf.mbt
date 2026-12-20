///|
pub enum SppfKind {
  Terminal(Int, Int) // (tok_sym, lexeme_hash)
  Symbol(Int)        // nonterminal sym
  Intermediate(Int, Int) // (prod_id, dot)
}

///|
pub struct PackedChild {
  rule_id : Int
  pivot : Int
  left : SppfNode?
  right : SppfNode
}

///|
pub struct SppfNode {
  id : Int
  kind : SppfKind
  left_pos : Int
  right_pos : Int
  packed : Array[PackedChild]
  mut tree_count : UInt64
  mut count_valid : Bool
}

///|
pub struct SppfForest {
  mut next_id : Int
  // Keyed by packed 64-bit integer: (tag, id_or_sym, dot, left_pos, right_pos)
  index : @hashmap.HashMap[String, SppfNode]
  all_nodes : Array[SppfNode]
}

///|
pub fn SppfForest::new() -> SppfForest {
  { next_id: 0, index: @hashmap.new(), all_nodes: [] }
}

///|
fn sppf_key(kind_tag : Int, a : Int, b : Int, l : Int, r : Int) -> String {
  let sb = StringBuilder::new()
  sb.write_string(kind_tag.to_string())
  sb.write_char(':')
  sb.write_string(a.to_string())
  sb.write_char(':')
  sb.write_string(b.to_string())
  sb.write_char(':')
  sb.write_string(l.to_string())
  sb.write_char(':')
  sb.write_string(r.to_string())
  sb.to_string()
}

///|
pub fn SppfForest::get_or_create_terminal(
  self : SppfForest,
  tok_sym : Int,
  lex_hash : Int,
  pos : Int,
) -> SppfNode {
  let key = sppf_key(0, tok_sym, 0, pos, pos + 1)
  match self.index.get(key) {
    Some(n) => n
    None => {
      let n : SppfNode = {
        id: self.next_id,
        kind: Terminal(tok_sym, lex_hash),
        left_pos: pos,
        right_pos: pos + 1,
        packed: [],
        tree_count: 1UL,
        count_valid: true,
      }
      self.next_id += 1
      self.index.set(key, n)
      self.all_nodes.push(n)
      n
    }
  }
}

///|
pub fn SppfForest::get_or_create_symbol(
  self : SppfForest,
  sym : Int,
  left_pos : Int,
  right_pos : Int,
) -> SppfNode {
  let key = sppf_key(1, sym, 0, left_pos, right_pos)
  match self.index.get(key) {
    Some(n) => n
    None => {
      let n : SppfNode = {
        id: self.next_id,
        kind: Symbol(sym),
        left_pos,
        right_pos,
        packed: [],
        tree_count: 0UL,
        count_valid: false,
      }
      self.next_id += 1
      self.index.set(key, n)
      self.all_nodes.push(n)
      n
    }
  }
}

///|
pub fn SppfForest::get_or_create_intermediate(
  self : SppfForest,
  prod_id : Int,
  dot : Int,
  left_pos : Int,
  right_pos : Int,
) -> SppfNode {
  let key = sppf_key(2, prod_id, dot, left_pos, right_pos)
  match self.index.get(key) {
    Some(n) => n
    None => {
      let n : SppfNode = {
        id: self.next_id,
        kind: Intermediate(prod_id, dot),
        left_pos,
        right_pos,
        packed: [],
        tree_count: 0UL,
        count_valid: false,
      }
      self.next_id += 1
      self.index.set(key, n)
      self.all_nodes.push(n)
      n
    }
  }
}

///|
/// Adds a packed derivation alternative to `parent` if not already present.
pub fn add_packed(
  parent : SppfNode,
  rule_id : Int,
  pivot : Int,
  left : SppfNode?,
  right : SppfNode,
) -> Unit {
  let left_id = match left {
    Some(ln) => ln.id
    None => -1
  }
  for p in parent.packed {
    let p_lid = match p.left {
      Some(ln) => ln.id
      None => -1
    }
    if p.rule_id == rule_id && p.pivot == pivot && p_lid == left_id && p.right.id == right.id {
      return
    }
  }
  parent.packed.push({ rule_id, pivot, left, right })
}

///|
/// Binarizes a multi-symbol reduction `rhs_nodes` under `rule_id` into WasmGC SPPF nodes,
/// sharing intermediate and symbol nodes across forked GLR stacks.
pub fn SppfForest::build_reduction_sppf(
  self : SppfForest,
  lhs_sym : Int,
  rule_id : Int,
  left_pos : Int,
  right_pos : Int,
  rhs_nodes : Array[SppfNode],
) -> SppfNode {
  let lhs_node = self.get_or_create_symbol(lhs_sym, left_pos, right_pos)
  let k = rhs_nodes.length()
  if k == 0 {
    // Epsilon production: single empty packed node referencing lhs itself? Represent with no left & self?
    // For epsilon, avoid cycle by checking empty packed list = 1 tree or handled separately.
    return lhs_node
  }
  if k == 1 {
    add_packed(lhs_node, rule_id, left_pos, None, rhs_nodes[0])
    return lhs_node
  }
  if k == 2 {
    add_packed(lhs_node, rule_id, rhs_nodes[0].right_pos, Some(rhs_nodes[0]), rhs_nodes[1])
    return lhs_node
  }
  // Binarize left-to-right via Intermediate(rule_id, dot) nodes for k >= 3
  let mut cur = self.get_or_create_intermediate(
    rule_id,
    2,
    rhs_nodes[0].left_pos,
    rhs_nodes[1].right_pos,
  )
  add_packed(cur, rule_id, rhs_nodes[0].right_pos, Some(rhs_nodes[0]), rhs_nodes[1])
  for i = 2; i < k - 1; i = i + 1 {
    let next_inter = self.get_or_create_intermediate(
      rule_id,
      i + 1,
      left_pos,
      rhs_nodes[i].right_pos,
    )
    add_packed(next_inter, rule_id, rhs_nodes[i].left_pos, Some(cur), rhs_nodes[i])
    cur = next_inter
  }
  let last = rhs_nodes[k - 1]
  add_packed(lhs_node, rule_id, last.left_pos, Some(cur), last)
  lhs_node
}

///|
/// Memoized DP over the WasmGC SPPF DAG counting total distinct parse trees.
pub fn count_parse_trees(node : SppfNode) -> UInt64 {
  if node.count_valid {
    return node.tree_count
  }
  match node.kind {
    Terminal(_, _) => {
      node.tree_count = 1UL
      node.count_valid = true
      1UL
    }
    Symbol(_) | Intermediate(_, _) => {
      if node.packed.length() == 0 {
        node.tree_count = 1UL
        node.count_valid = true
        return 1UL
      }
      // Guard against cycles by marking early with 0
      node.count_valid = true
      node.tree_count = 0UL
      let mut total = 0UL
      for pk in node.packed {
        let rc = count_parse_trees(pk.right)
        let lc = match pk.left {
          Some(l) => count_parse_trees(l)
          None => 1UL
        }
        total += lc * rc
      }
      node.tree_count = total
      total
    }
  }
}

///|
fn sppf_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Canonical structural hash of the entire SPPF forest.
pub fn hash_sppf_forest(forest : SppfForest, root : SppfNode) -> UInt64 {
  let mut h = 14695981039346656037UL
  h = sppf_mix(h, count_parse_trees(root))
  h = sppf_mix(h, forest.all_nodes.length().to_uint64())
  let mut packed_total = 0
  let mut shared_nodes = 0
  for n in forest.all_nodes {
    let ktag = match n.kind {
      Terminal(s, lh) => (s << 16) ^ lh
      Symbol(s) => 0x1000000 | s
      Intermediate(r, d) => 0x2000000 | (r << 8) | d
    }
    h = sppf_mix(h, ktag.to_uint64())
    h = sppf_mix(h, ((n.left_pos << 16) | n.right_pos).to_uint64())
    let pc = n.packed.length()
    packed_total += pc
    if pc > 1 {
      shared_nodes += 1
    }
    h = sppf_mix(h, pc.to_uint64())
    for pk in n.packed {
      h = sppf_mix(h, pk.rule_id.to_uint64())
      h = sppf_mix(h, pk.pivot.to_uint64())
    }
  }
  h = sppf_mix(h, packed_total.to_uint64())
  h = sppf_mix(h, shared_nodes.to_uint64())
  h
}

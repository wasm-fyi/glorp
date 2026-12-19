///|
pub struct PhyloNode {
  id : Int
  mut taxon : Int // >= 0 for leaf, -1 for internal
  mut branch_len : Double
  children : Array[PhyloNode]
  mut clade_mask : UInt
}

///|
pub struct ParsedTree {
  root : PhyloNode
  nodes : Array[PhyloNode]
  observed_mask : UInt
}

///|
fn parse_float_slice(chars : Array[Char], pos_ref : Ref[Int]) -> Double {
  let n = chars.length()
  let mut i = pos_ref.val
  let mut val = 0.0
  let mut frac = 0.0
  let mut scale = 0.1
  let mut in_frac = false
  while i < n {
    let ch = chars[i]
    if ch >= '0' && ch <= '9' {
      let d = (ch.to_int() - '0'.to_int()).to_double()
      if in_frac {
        frac = frac + d * scale
        scale = scale * 0.1
      } else {
        val = val * 10.0 + d
      }
      i = i + 1
    } else if ch == '.' && not(in_frac) {
      in_frac = true
      i = i + 1
    } else {
      break
    }
  }
  pos_ref.val = i
  val + frac
}

///|
fn parse_label(chars : Array[Char], pos_ref : Ref[Int]) -> String {
  let buf = StringBuilder::new()
  let n = chars.length()
  let mut i = pos_ref.val
  while i < n {
    let ch = chars[i]
    if ch == ',' || ch == ')' || ch == ':' || ch == ';' || ch == '(' {
      break
    }
    buf.write_char(ch)
    i = i + 1
  }
  pos_ref.val = i
  buf.to_string()
}

///|
fn parse_taxon_id(label : String) -> Int {
  // Taxa are named T0..T17
  if label.length() < 2 {
    return -1
  }
  let mut id = 0
  let mut i = 1
  let len = label.length()
  while i < len {
    let c = label[i].to_int()
    if c >= '0'.to_int() && c <= '9'.to_int() {
      id = id * 10 + (c - '0'.to_int())
    }
    i = i + 1
  }
  if id >= 0 && id < N_TAXA {
    id
  } else {
    -1
  }
}

///|
fn parse_subtree(
  chars : Array[Char],
  pos_ref : Ref[Int],
  nodes : Array[PhyloNode],
) -> PhyloNode {
  let id = nodes.length()
  let node : PhyloNode = {
    id,
    taxon: -1,
    branch_len: 0.0,
    children: [],
    clade_mask: 0U,
  }
  nodes.push(node)

  let n = chars.length()
  if pos_ref.val < n && chars[pos_ref.val] == '(' {
    pos_ref.val = pos_ref.val + 1
    let first = parse_subtree(chars, pos_ref, nodes)
    node.children.push(first)
    while pos_ref.val < n && chars[pos_ref.val] == ',' {
      pos_ref.val = pos_ref.val + 1
      let child = parse_subtree(chars, pos_ref, nodes)
      node.children.push(child)
    }
    if pos_ref.val < n && chars[pos_ref.val] == ')' {
      pos_ref.val = pos_ref.val + 1
    }
    // Optional internal support/label
    let _lbl = parse_label(chars, pos_ref)
  } else {
    let lbl = parse_label(chars, pos_ref)
    let tid = parse_taxon_id(lbl)
    node.taxon = tid
    if tid >= 0 {
      node.clade_mask = 1U << tid
    }
  }

  if pos_ref.val < n && chars[pos_ref.val] == ':' {
    pos_ref.val = pos_ref.val + 1
    node.branch_len = parse_float_slice(chars, pos_ref)
  }

  if node.children.length() > 0 {
    let mut mask = 0U
    for i = 0; i < node.children.length(); i = i + 1 {
      mask = mask | node.children[i].clade_mask
    }
    node.clade_mask = mask
  }
  node
}

///|
pub fn parse_newick(text : String) -> ParsedTree {
  let chars : Array[Char] = []
  for ch in text {
    chars.push(ch)
  }
  let pos_ref : Ref[Int] = { val: 0 }
  let nodes : Array[PhyloNode] = []
  let root = parse_subtree(chars, pos_ref, nodes)
  { root, nodes, observed_mask: root.clade_mask }
}

///|
pub fn serialize_newick(node : PhyloNode) -> String {
  let buf = StringBuilder::new()
  fn write_node(nd : PhyloNode, b : StringBuilder) -> Unit {
    if nd.children.length() == 0 {
      b.write_string("T")
      b.write_string(nd.taxon.to_string())
    } else {
      b.write_char('(')
      for i = 0; i < nd.children.length(); i = i + 1 {
        if i > 0 {
          b.write_char(',')
        }
        write_node(nd.children[i], b)
      }
      b.write_char(')')
    }
    if nd.branch_len > 0.0 {
      b.write_char(':')
      let millis = (nd.branch_len * 1000.0 + 0.5).to_int()
      let whole = millis / 1000
      let frac = millis % 1000
      b.write_string(whole.to_string())
      b.write_char('.')
      if frac < 100 {
        b.write_char('0')
      }
      if frac < 10 {
        b.write_char('0')
      }
      b.write_string(frac.to_string())
    }
  }
  write_node(node, buf)
  buf.write_char(';')
  buf.to_string()
}

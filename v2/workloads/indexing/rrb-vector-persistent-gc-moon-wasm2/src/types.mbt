// ============================================================================
// Bagwell-Rompf Relaxed Radix Balanced (RRB) Tree Types on WasmGC Heap
// ============================================================================

const BITS : Int = 5
const BRANCH : Int = 32
const MASK : Int = 31

priv enum RrbNode {
  Leaf(FixedArray[UInt64])
  Balanced(FixedArray[RrbNode])
  Relaxed(FixedArray[RrbNode], FixedArray[Int]) // children, cumulative size table
}

priv struct RrbVector {
  len : Int
  shift : Int
  root : RrbNode?
  tail : FixedArray[UInt64]
}

priv suberror RrbError {
  OutOfBounds(Int, Int)
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn node_size(node : RrbNode, shift : Int) -> Int {
  match node {
    Leaf(elems) => elems.length()
    Balanced(children) => {
      let n = children.length()
      if n == 0 {
        0
      } else {
        let full_sub = 1 << shift
        (n - 1) * full_sub + node_size(children[n - 1], shift - BITS)
      }
    }
    Relaxed(_, sizes) => {
      let n = sizes.length()
      if n == 0 { 0 } else { sizes[n - 1] }
    }
  }
}

fn node_children(node : RrbNode) -> FixedArray[RrbNode] {
  match node {
    Balanced(c) => c
    Relaxed(c, _) => c
    Leaf(_) => []
  }
}

fn is_balanced_children(children : FixedArray[RrbNode], shift : Int) -> Bool {
  let n = children.length()
  if n == 0 {
    return true
  }
  let full_sub = 1 << shift
  for i = 0; i < n - 1; i = i + 1 {
    if node_size(children[i], shift - BITS) != full_sub {
      return false
    }
  }
  match children[n - 1] {
    Relaxed(_, _) => false
    _ => true
  }
}

fn make_internal_node(children : FixedArray[RrbNode], shift : Int) -> RrbNode {
  let n = children.length()
  if is_balanced_children(children, shift) {
    Balanced(children)
  } else {
    let sizes = FixedArray::make(n, 0)
    let mut acc = 0
    for i = 0; i < n; i = i + 1 {
      acc = acc + node_size(children[i], shift - BITS)
      sizes[i] = acc
    }
    Relaxed(children, sizes)
  }
}

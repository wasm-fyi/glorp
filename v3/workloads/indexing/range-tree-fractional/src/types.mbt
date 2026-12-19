// ============================================================================
// 2D Layered Range Tree + Fractional Cascading Types on WasmGC Heap
// ============================================================================

priv struct Point2D {
  x : Int
  y : Int
  id : Int
  weight : UInt64
}

priv struct CascadeEntry {
  y : Int
  pt_idx : Int
  left_ptr : Int
  right_ptr : Int
}

priv enum RangeNode {
  Leaf(Int, Int, FixedArray[CascadeEntry]) // min_x, max_x, y_sorted
  Internal(Int, Int, FixedArray[CascadeEntry], RangeNode, RangeNode)
}

priv suberror RangeQueryError {
  InvalidBounds(Int, Int, Int, Int)
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///| Error raised on malformed high-dimensional queries
pub suberror BallQueryError {
  DimensionMismatch(Int, Int)
  InvalidK(Int)
  NonFiniteCoordinate
}

///| Heap entry for max-heap k-NN priority queue (largest distance on top)
pub struct Neighbor {
  dist2 : Double
  point_idx : Int
}

///|
pub impl Compare for Neighbor with compare(self : Neighbor, other : Neighbor) -> Int {
  if self.dist2 < other.dist2 {
    -1
  } else if self.dist2 > other.dist2 {
    1
  } else if self.point_idx < other.point_idx {
    -1
  } else if self.point_idx > other.point_idx {
    1
  } else {
    0
  }
}

///|
pub impl Eq for Neighbor with equal(self : Neighbor, other : Neighbor) -> Bool {
  self.dist2 == other.dist2 && self.point_idx == other.point_idx
}

///| GC-allocated Omohundro Ball-Tree node with enclosing hypersphere (center, radius)
pub enum BallNode {
  Leaf(FixedArray[Double], Double, Array[Int])
  Internal(FixedArray[Double], Double, Int, BallNode, BallNode)
}

///| Search telemetry
pub struct SearchStats {
  mut nodes_visited : Int
  mut nodes_pruned : Int
  mut leaves_scanned : Int
}

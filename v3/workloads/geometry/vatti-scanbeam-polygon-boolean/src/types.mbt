pub suberror ClipError {
  DegenerateRing
  ScanbeamOverflow
}

#derive(Eq)
pub enum ClipType {
  Union
  Intersection
  Difference
  Xor
}

#derive(Eq)
pub enum PolyType {
  Subject
  Clip
}

#derive(Eq)
pub enum FillRule {
  EvenOdd
  NonZero
}

#derive(Eq)
pub enum EdgeSide {
  Left
  Right
}

#derive(Eq)
pub struct IPoint {
  x : Int64
  y : Int64
}

pub fn ipoint(x : Int64, y : Int64) -> IPoint {
  { x, y }
}

pub struct TEdge {
  id : Int
  bot : IPoint
  top : IPoint
  mut curr : IPoint
  mut dx : Double
  poly_type : PolyType
  mut side : EdgeSide
  wind_delta : Int
  mut wind_cnt : Int
  mut wind_cnt2 : Int
  mut out_idx : Int
  mut next_in_lml : TEdge?
  mut is_maxima : Bool
  mut max_pair : TEdge?
  mut in_ael : Bool
  mut prev_in_ael : TEdge?
  mut next_in_ael : TEdge?
}

pub struct LocalMinima {
  y : Int64
  left_bound : TEdge?
  right_bound : TEdge?
}

pub struct OutPt {
  id : Int
  pt : IPoint
  mut next : OutPt?
  mut prev : OutPt?
}

pub struct OutRec {
  idx : Int
  mut pts : OutPt?
}

pub struct IntersectNode {
  edge1 : TEdge
  edge2 : TEdge
  pt : IPoint
}

#derive(Eq)
pub struct ScanY {
  y : Int64
}

// Min-heap ordering for Scanbeam Y (smallest Y popped first)
pub impl Compare for ScanY with compare(self, other) {
  if self.y < other.y {
    1
  } else if self.y > other.y {
    -1
  } else {
    0
  }
}

pub fn poly_signed_area2(pts : Array[IPoint]) -> Int64 {
  let n = pts.length()
  if n < 3 {
    return 0L
  }
  let mut sum = 0L
  for i = 0; i < n; i = i + 1 {
    let a = pts[i]
    let b = pts[(i + 1) % n]
    sum += a.x * b.y - b.x * a.y
  }
  sum
}

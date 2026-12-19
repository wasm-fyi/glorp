///|
pub struct BBox {
  cx : Double
  cy : Double
  w : Double
  h : Double
}

///|
pub struct Detection {
  bbox : BBox
  score : Double
}

///|
pub struct Track {
  id : Int
  x : FixedArray[Double] // 8-state EKF: [cx, cy, s (area), r (w/h), vx, vy, vs, vr]
  p : FixedArray[Double] // 8x8 covariance matrix (64 entries)
  mut hits : Int
  mut hit_streak : Int
  mut age : Int
  mut time_since_update : Int
  history : Array[BBox]
}

///|
pub suberror SortError {
  SingularInnovation(Int)
  InvalidDetection(Int)
}

///|
pub fn bbox_iou(a : BBox, b : BBox) -> Double {
  let ax1 = a.cx - 0.5 * a.w
  let ay1 = a.cy - 0.5 * a.h
  let ax2 = a.cx + 0.5 * a.w
  let ay2 = a.cy + 0.5 * a.h
  let bx1 = b.cx - 0.5 * b.w
  let by1 = b.cy - 0.5 * b.h
  let bx2 = b.cx + 0.5 * b.w
  let by2 = b.cy + 0.5 * b.h

  let ix1 = if ax1 > bx1 { ax1 } else { bx1 }
  let iy1 = if ay1 > by1 { ay1 } else { by1 }
  let ix2 = if ax2 < bx2 { ax2 } else { bx2 }
  let iy2 = if ay2 < by2 { ay2 } else { by2 }

  let iw = ix2 - ix1
  let ih = iy2 - iy1
  if iw <= 0.0 || ih <= 0.0 {
    return 0.0
  }
  let inter = iw * ih
  let uni = a.w * a.h + b.w * b.h - inter
  if uni <= 1.0e-12 {
    0.0
  } else {
    inter / uni
  }
}

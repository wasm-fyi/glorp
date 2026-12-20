///|
pub struct BBox {
  mut x : Int
  mut y : Int
  mut w : Int
  mut h : Int
}

///|
pub struct TrackState {
  mut cx : Double
  mut cy : Double
  mut major : Double
  mut minor : Double
  mut angle : Double
  mut m00 : Double
  bbox : BBox
}

///|
pub struct HueModel {
  bins : FixedArray[Double]
  n_bins : Int
}

///|
pub struct FrameRGB {
  w : Int
  h : Int
  data : FixedArray[Int]
}

///|
pub fn BBox::new(x : Int, y : Int, w : Int, h : Int) -> BBox {
  { x, y, w, h }
}

///|
pub fn TrackState::new(bbox : BBox) -> TrackState {
  {
    cx: bbox.x.to_double() + bbox.w.to_double() * 0.5,
    cy: bbox.y.to_double() + bbox.h.to_double() * 0.5,
    major: bbox.w.to_double(),
    minor: bbox.h.to_double(),
    angle: 0.0,
    m00: 0.0,
    bbox,
  }
}

///|
pub fn clamp_int(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

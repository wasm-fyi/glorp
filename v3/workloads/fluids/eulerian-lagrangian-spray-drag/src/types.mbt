/// WasmGC domain types, parcel quadtree, and exception hierarchy for two-way spray solver.

pub suberror SprayError {
  ParcelEvaporated(Int)
  ShatterBreakup(Int, Double)
}

pub struct Parcel {
  id : Int
  mut x : Double
  mut y : Double
  mut u : Double
  mut v : Double
  mut diam : Double
  mut temp : Double
  mut mass : Double
  mut num_drops : Double
  mut tab_y : Double
  mut tab_ydot : Double
  mut active : Bool
}

pub enum QuadNode {
  Leaf(Array[Parcel])
  Branch(QuadNode, QuadNode, QuadNode, QuadNode, Double, Double, Double)
}

pub struct MacGrid {
  nx : Int
  ny : Int
  dx : Double
  u : Array[Double]
  v : Array[Double]
  u_tmp : Array[Double]
  v_tmp : Array[Double]
  p : Array[Double]
  div : Array[Double]
  t_gas : Array[Double]
  t_tmp : Array[Double]
  y_vap : Array[Double]
  y_tmp : Array[Double]
  src_fx : Array[Double]
  src_fy : Array[Double]
  src_mass : Array[Double]
  src_heat : Array[Double]
}

pub fn MacGrid::new(nx : Int, ny : Int, dx : Double) -> MacGrid {
  let n = nx * ny
  {
    nx,
    ny,
    dx,
    u: Array::make(n, 0.0),
    v: Array::make(n, 0.0),
    u_tmp: Array::make(n, 0.0),
    v_tmp: Array::make(n, 0.0),
    p: Array::make(n, 0.0),
    div: Array::make(n, 0.0),
    t_gas: Array::make(n, 620.0), // Hot crossflow gas (620 K)
    t_tmp: Array::make(n, 620.0),
    y_vap: Array::make(n, 0.0),
    y_tmp: Array::make(n, 0.0),
    src_fx: Array::make(n, 0.0),
    src_fy: Array::make(n, 0.0),
    src_mass: Array::make(n, 0.0),
    src_heat: Array::make(n, 0.0),
  }
}

pub fn MacGrid::idx(self : MacGrid, x : Int, y : Int) -> Int {
  y * self.nx + x
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

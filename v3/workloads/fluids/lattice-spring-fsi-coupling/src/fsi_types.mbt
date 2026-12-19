/// WasmGC data structures for Lagrangian immersed-boundary membranes and Eulerian MAC fluid grid.

pub struct LagNode {
  mut x : Double
  mut y : Double
  mut vx : Double
  mut vy : Double
  mut fx : Double
  mut fy : Double
  anchor_x : Double
  anchor_y : Double
  pinned : Bool
  phase : Double
}

pub struct SpringEdge {
  a : Int
  b : Int
  rest_len : Double
  stiffness : Double
  damping : Double
}

pub struct BendTriplet {
  a : Int
  b : Int
  c : Int
  k_bend : Double
}

pub struct ImmersedBody {
  nodes : Array[LagNode]
  edges : Array[SpringEdge]
  bends : Array[BendTriplet]
  ds : Double
  force_law : (LagNode, Double) -> (Double, Double)
}

pub struct FluidGrid {
  nx : Int
  ny : Int
  h : Double
  u : Array[Double]
  v : Array[Double]
  u_tmp : Array[Double]
  v_tmp : Array[Double]
  p : Array[Double]
  div : Array[Double]
  fx : Array[Double]
  fy : Array[Double]
}

pub fn FluidGrid::new(nx : Int, ny : Int, h : Double) -> FluidGrid {
  let n = nx * ny
  {
    nx,
    ny,
    h,
    u: Array::make(n, 0.0),
    v: Array::make(n, 0.0),
    u_tmp: Array::make(n, 0.0),
    v_tmp: Array::make(n, 0.0),
    p: Array::make(n, 0.0),
    div: Array::make(n, 0.0),
    fx: Array::make(n, 0.0),
    fy: Array::make(n, 0.0),
  }
}

pub fn FluidGrid::idx(self : FluidGrid, x : Int, y : Int) -> Int {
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

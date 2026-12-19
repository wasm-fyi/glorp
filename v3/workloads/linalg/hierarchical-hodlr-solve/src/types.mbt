// Core WasmGC types for the HODLR hierarchical off-diagonal low-rank solver

pub struct Point2D {
  x : Double
  y : Double
}

pub struct DenseMat {
  rows : Int
  cols : Int
  data : Array[Double]
}

pub fn DenseMat::zeros(rows : Int, cols : Int) -> DenseMat {
  { rows, cols, data: Array::make(rows * cols, 0.0) }
}

pub fn DenseMat::get(self : DenseMat, r : Int, c : Int) -> Double {
  self.data[r * self.cols + c]
}

pub fn DenseMat::set(self : DenseMat, r : Int, c : Int, v : Double) -> Unit {
  self.data[r * self.cols + c] = v
}

pub struct LuFactor {
  n : Int
  lu : Array[Double]
  piv : Array[Int]
}

pub fn LuFactor::empty() -> LuFactor {
  { n: 0, lu: Array::make(0, 0.0), piv: Array::make(0, 0) }
}

// Low-rank off-diagonal block representing M = U * V^T
// u is (rows x rank) row-major, v is (cols x rank) row-major
pub struct LowRank {
  rows : Int
  cols : Int
  rank : Int
  u : Array[Double]
  v : Array[Double]
}

pub fn LowRank::u_at(self : LowRank, r : Int, k : Int) -> Double {
  self.u[r * self.rank + k]
}

pub fn LowRank::v_at(self : LowRank, c : Int, k : Int) -> Double {
  self.v[c * self.rank + k]
}

pub struct LeafBlock {
  row_start : Int
  size : Int
  dense : DenseMat
  mut lu : LuFactor
}

pub struct InternalBlock {
  row_start : Int
  size : Int
  mid : Int
  left : HodlrNode
  right : HodlrNode
  off12 : LowRank // (n1 x n2) block A_12 = U_12 * V_12^T
  off21 : LowRank // (n2 x n1) block A_21 = U_21 * V_21^T
  mut w12 : DenseMat // n1 x k1 = A_11^{-1} * U_12
  mut w21 : DenseMat // n2 x k2 = A_22^{-1} * U_21
  mut cap_lu : LuFactor // (k1 + k2) x (k1 + k2) Woodbury capacitance LU
}

pub enum HodlrNode {
  Leaf(LeafBlock)
  Internal(InternalBlock)
}

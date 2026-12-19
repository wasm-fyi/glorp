///|
pub struct WindkesselTerm {
  r1 : Double
  c_comp : Double
  r2 : Double
  mut p_cap : Double
  mut q_last : Double
}

///|
pub enum VesselBoundary {
  Bifurcation(VesselNode, VesselNode)
  Windkessel(WindkesselTerm)
}

///|
pub struct VesselNode {
  id : Int
  length : Double
  r0 : Double
  a0 : Double
  beta : Double
  n_cells : Int
  dx : Double
  area : FixedArray[Double]
  flow : FixedArray[Double]
  area_pred : FixedArray[Double]
  flow_pred : FixedArray[Double]
  wss : FixedArray[Double]
  wss_abs_sum : FixedArray[Double]
  wss_signed_sum : FixedArray[Double]
  boundary : VesselBoundary
}

///|
fn make_vessel(
  id : Int,
  length : Double,
  r0 : Double,
  eh_over_r : Double,
  n_cells : Int,
  boundary : VesselBoundary,
) -> VesselNode {
  let pi = 3.14159265358979323846
  let a0 = pi * r0 * r0
  // beta = (4/3) * sqrt(pi) * (E * h) / A0  (Olufsen / Alastruey 1D arterial stiffness)
  let eh = eh_over_r * r0
  let beta = (4.0 / 3.0) * pi.sqrt() * eh / a0
  let dx = length / n_cells.to_double()
  {
    id,
    length,
    r0,
    a0,
    beta,
    n_cells,
    dx,
    area: FixedArray::make(n_cells, a0),
    flow: FixedArray::make(n_cells, 0.0),
    area_pred: FixedArray::make(n_cells, a0),
    flow_pred: FixedArray::make(n_cells, 0.0),
    wss: FixedArray::make(n_cells, 0.0),
    wss_abs_sum: FixedArray::make(n_cells, 0.0),
    wss_signed_sum: FixedArray::make(n_cells, 0.0),
    boundary,
  }
}

///|
fn make_wk(r1 : Double, c_comp : Double, r2 : Double) -> VesselBoundary {
  Windkessel({ r1, c_comp, r2, p_cap: p_diastolic, q_last: 0.0 })
}

///|
/// Construct a 15-segment branching human systemic arterial tree on the WasmGC heap.
pub fn build_arterial_tree() -> VesselNode {
  // Terminal arterioles (8 Windkessel beds)
  let r_carotid = make_vessel(8, 0.14, 0.0028, 5.2e5, 8, make_wk(2.8e8, 1.4e-10, 4.5e9))
  let r_subclav = make_vessel(9, 0.22, 0.0032, 4.8e5, 10, make_wk(2.2e8, 1.8e-10, 3.6e9))
  let l_carotid = make_vessel(10, 0.15, 0.0027, 5.2e5, 8, make_wk(2.9e8, 1.3e-10, 4.6e9))
  let l_subclav = make_vessel(11, 0.23, 0.0031, 4.8e5, 10, make_wk(2.3e8, 1.7e-10, 3.7e9))
  let renal_l   = make_vessel(12, 0.05, 0.0026, 4.5e5, 6, make_wk(1.9e8, 2.2e-10, 2.4e9))
  let renal_r   = make_vessel(13, 0.05, 0.0026, 4.5e5, 6, make_wk(1.9e8, 2.2e-10, 2.4e9))
  let l_femoral = make_vessel(14, 0.36, 0.0036, 6.2e5, 14, make_wk(2.5e8, 1.6e-10, 3.8e9))
  let r_femoral = make_vessel(15, 0.36, 0.0036, 6.2e5, 14, make_wk(2.5e8, 1.6e-10, 3.8e9))

  // Intermediate bifurcating arteries
  let brachio = make_vessel(4, 0.04, 0.0058, 3.9e5, 6, Bifurcation(r_carotid, r_subclav))
  let arch_b  = make_vessel(5, 0.05, 0.0085, 3.6e5, 6, Bifurcation(l_carotid, l_subclav))
  let iliac_pair = make_vessel(6, 0.12, 0.0068, 4.8e5, 8, Bifurcation(l_femoral, r_femoral))
  let renal_pair = make_vessel(7, 0.07, 0.0074, 4.4e5, 6, Bifurcation(renal_l, renal_r))

  // Thoracic & abdominal aorta segments
  let abd_aorta  = make_vessel(3, 0.14, 0.0082, 4.2e5, 10, Bifurcation(renal_pair, iliac_pair))
  let desc_aorta = make_vessel(2, 0.18, 0.0102, 3.5e5, 12, Bifurcation(arch_b, abd_aorta))

  // Ascending aorta root
  make_vessel(1, 0.06, 0.0128, 3.2e5, 8, Bifurcation(brachio, desc_aorta))
}

/// Deformable heart-valve leaflets & undulating fish membrane spring-lattice mechanics.

pub fn build_heart_valve_leaflet(
  is_upper : Bool,
  nx : Int,
  ny : Int,
  h : Double,
) -> ImmersedBody {
  let num_nodes = 14
  let x_root = 0.30 * (nx - 1).to_double() * h
  let dom_h = (ny - 1).to_double() * h
  let y_root = if is_upper { dom_h - 1.5 * h } else { 1.5 * h }
  let leaflet_len = 0.34 * dom_h
  let ds = leaflet_len / (num_nodes - 1).to_double()

  let nodes : Array[LagNode] = []
  for i = 0; i < num_nodes; i = i + 1 {
    let s = i.to_double() / (num_nodes - 1).to_double()
    let angle = 0.32 * s
    let dir_y = if is_upper { -1.0 } else { 1.0 }
    let x = x_root + leaflet_len * s * @math.sin(angle) * 0.55
    let y = y_root + dir_y * leaflet_len * s * @math.cos(angle)
    nodes.push({
      x,
      y,
      vx: 0.0,
      vy: 0.0,
      fx: 0.0,
      fy: 0.0,
      anchor_x: x,
      anchor_y: y,
      pinned: i == 0,
      phase: s,
    })
  }

  let edges : Array[SpringEdge] = []
  for i = 0; i < num_nodes - 1; i = i + 1 {
    let dx = nodes[i + 1].x - nodes[i].x
    let dy = nodes[i + 1].y - nodes[i].y
    let rl = (dx * dx + dy * dy).sqrt()
    edges.push({ a: i, b: i + 1, rest_len: rl, stiffness: 2600.0, damping: 4.5 })
  }

  let bends : Array[BendTriplet] = []
  for i = 1; i < num_nodes - 1; i = i + 1 {
    bends.push({ a: i - 1, b: i, c: i + 1, k_bend: 28.0 })
  }

  let tether_law = fn(nd : LagNode, _t : Double) -> (Double, Double) {
    if nd.pinned {
      (0.0, 0.0)
    } else {
      let k_tether = 110.0 * (1.0 - 0.65 * nd.phase)
      (k_tether * (nd.anchor_x - nd.x), k_tether * (nd.anchor_y - nd.y))
    }
  }

  { nodes, edges, bends, ds, force_law: tether_law }
}

pub fn build_swimming_fish(nx : Int, ny : Int, h : Double) -> ImmersedBody {
  let num_nodes = 18
  let x0 = 0.52 * (nx - 1).to_double() * h
  let body_len = 0.28 * (nx - 1).to_double() * h
  let y_mid = 0.50 * (ny - 1).to_double() * h
  let ds = body_len / (num_nodes - 1).to_double()

  let nodes : Array[LagNode] = []
  for i = 0; i < num_nodes; i = i + 1 {
    let s = i.to_double() / (num_nodes - 1).to_double()
    let x = x0 + s * body_len
    nodes.push({
      x,
      y: y_mid,
      vx: 0.0,
      vy: 0.0,
      fx: 0.0,
      fy: 0.0,
      anchor_x: x,
      anchor_y: y_mid,
      pinned: false,
      phase: s,
    })
  }

  let edges : Array[SpringEdge] = []
  for i = 0; i < num_nodes - 1; i = i + 1 {
    edges.push({ a: i, b: i + 1, rest_len: ds, stiffness: 3200.0, damping: 5.0 })
  }
  let bends : Array[BendTriplet] = []
  for i = 1; i < num_nodes - 1; i = i + 1 {
    bends.push({ a: i - 1, b: i, c: i + 1, k_bend: 42.0 })
  }

  // Active carangiform swimming traveling-wave target curvature force law
  let swim_law = fn(nd : LagNode, t : Double) -> (Double, Double) {
    let amp = 0.045 * (0.25 + 0.75 * nd.phase * nd.phase)
    let target_y = nd.anchor_y + amp * @math.sin(2.0 * @math.PI * (1.8 * nd.phase - 4.2 * t))
    let k_act = 420.0
    (180.0 * (nd.anchor_x - nd.x), k_act * (target_y - nd.y))
  }

  { nodes, edges, bends, ds, force_law: swim_law }
}

pub fn evaluate_structural_forces(body : ImmersedBody, t : Double) -> Double {
  let mut elastic_energy = 0.0
  for i = 0; i < body.nodes.length(); i = i + 1 {
    let nd = body.nodes[i]
    let (fx0, fy0) = (body.force_law)(nd, t)
    nd.fx = fx0
    nd.fy = fy0
  }

  // Hookean stretching + Kelvin-Voigt damping springs
  for e_i = 0; e_i < body.edges.length(); e_i = e_i + 1 {
    let e = body.edges[e_i]
    let na = body.nodes[e.a]
    let nb = body.nodes[e.b]
    let dx = nb.x - na.x
    let dy = nb.y - na.y
    let len = (dx * dx + dy * dy).sqrt()
    if len > 1.0e-9 {
      let stretch = len - e.rest_len
      elastic_energy = elastic_energy + 0.5 * e.stiffness * stretch * stretch
      let nx = dx / len
      let ny = dy / len
      let vrel = (nb.vx - na.vx) * nx + (nb.vy - na.vy) * ny
      let fmag = e.stiffness * stretch + e.damping * vrel
      let fx = fmag * nx
      let fy = fmag * ny
      na.fx = na.fx + fx
      na.fy = na.fy + fy
      nb.fx = nb.fx - fx
      nb.fy = nb.fy - fy
    }
  }

  // Discrete Euler-Bernoulli bending resistance on consecutive node triplets
  for b_i = 0; b_i < body.bends.length(); b_i = b_i + 1 {
    let b = body.bends[b_i]
    let na = body.nodes[b.a]
    let nb = body.nodes[b.b]
    let nc = body.nodes[b.c]
    let mx = 0.5 * (na.x + nc.x) - nb.x
    let my = 0.5 * (na.y + nc.y) - nb.y
    elastic_energy = elastic_energy + 0.5 * b.k_bend * (mx * mx + my * my)
    let fx = b.k_bend * mx
    let fy = b.k_bend * my
    nb.fx = nb.fx + 2.0 * fx
    nb.fy = nb.fy + 2.0 * fy
    na.fx = na.fx - fx
    na.fy = na.fy - fy
    nc.fx = nc.fx - fx
    nc.fy = nc.fy - fy
  }

  elastic_energy
}

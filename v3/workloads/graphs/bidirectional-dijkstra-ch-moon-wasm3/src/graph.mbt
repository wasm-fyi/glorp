pub fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

pub struct Edge {
  to : Int
  w : Int
  mid : Int // -1 for original edge, contracted vertex id for shortcut
}

pub struct RoadGraph {
  n : Int
  fwd : Array[Array[Edge]]
  rev : Array[Array[Edge]]
}

pub fn RoadGraph::new(n : Int) -> RoadGraph {
  let fwd : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  let rev : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  { n, fwd, rev }
}

pub fn RoadGraph::add_edge(self : RoadGraph, u : Int, v : Int, w : Int) -> Unit {
  self.fwd[u].push({ to: v, w, mid: -1 })
  self.rev[v].push({ to: u, w, mid: -1 })
}

///| Builds an asymmetric weighted road network with arterial corridors,
///| diagonal expressways, and river bridge bottlenecks.
pub fn build_urban_road_network(gw : Int, gh : Int, seed : UInt64) -> RoadGraph {
  let n = gw * gh
  let g = RoadGraph::new(n)
  let mut rng = seed
  let river_x = gw / 2 - 1

  for y = 0; y < gh; y = y + 1 {
    for x = 0; x < gw; x = x + 1 {
      let u = y * gw + x
      let art_x = y % 4 == 0
      let art_y = x % 4 == 0

      if x + 1 < gw {
        let is_bridge = y == 3 || y == gh / 2 || y == gh - 4
        if x != river_x || is_bridge {
          let v = y * gw + (x + 1)
          rng = splitmix64(rng)
          let base = if art_x { 35 } else { 85 }
          let jit = (rng % 29UL).to_int()
          let asym = if (x + y) % 2 == 0 { 6 } else { -4 }
          g.add_edge(u, v, base + jit + asym)
          g.add_edge(v, u, base + jit - asym)
        }
      }

      if y + 1 < gh {
        let v = (y + 1) * gw + x
        rng = splitmix64(rng)
        let base = if art_y { 35 } else { 85 }
        let jit = (rng % 29UL).to_int()
        let asym = if (x * 3 + y) % 2 == 0 { 5 } else { -3 }
        g.add_edge(u, v, base + jit + asym)
        g.add_edge(v, u, base + jit - asym)
      }

      // Express bypass links on 4x4 arterial grid (never crossing river directly)
      if x % 4 == 0 && y % 4 == 0 && x + 4 < gw && y + 4 < gh {
        if !(x <= river_x && x + 4 > river_x) {
          let v = (y + 4) * gw + (x + 4)
          rng = splitmix64(rng)
          let w = 185 + (rng % 35UL).to_int()
          g.add_edge(u, v, w)
          g.add_edge(v, u, w + 9)
        }
      }
    }
  }
  g
}

///| Builds a multi-ring radial highway & local connector graph.
pub fn build_radial_highway_network(rings : Int, sectors : Int, seed : UInt64) -> RoadGraph {
  let n = rings * sectors + 1 // node n-1 is central hub
  let hub = n - 1
  let g = RoadGraph::new(n)
  let mut rng = seed

  for r = 0; r < rings; r = r + 1 {
    for s = 0; s < sectors; s = s + 1 {
      let u = r * sectors + s
      let next_s = (s + 1) % sectors
      let v_ring = r * sectors + next_s
      rng = splitmix64(rng)
      let ring_base = if r == rings - 1 { 40 } else if r == 1 { 55 } else { 80 }
      let rw = ring_base + (rng % 24UL).to_int()
      g.add_edge(u, v_ring, rw)
      g.add_edge(v_ring, u, rw + ((s % 3) - 1) * 4)

      if r + 1 < rings {
        let v_out = (r + 1) * sectors + s
        rng = splitmix64(rng)
        let sp_w = 60 + (rng % 30UL).to_int()
        g.add_edge(u, v_out, sp_w)
        g.add_edge(v_out, u, sp_w + 5)
      }
    }
  }

  for s = 0; s < sectors; s = s + 1 {
    if s % 3 == 0 {
      let u = s
      rng = splitmix64(rng)
      let hw = 45 + (rng % 20UL).to_int()
      g.add_edge(hub, u, hw)
      g.add_edge(u, hub, hw + 3)
    }
  }
  g
}

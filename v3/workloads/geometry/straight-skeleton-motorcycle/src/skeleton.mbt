pub struct KineticEdge {
  id : Int
  p0 : Vec2
  dir : Vec2
  normal : Vec2
  mut alive : Bool
}

pub struct WaveVertex {
  id : Int
  pos0 : Vec2
  t0 : Double
  vel : Vec2
  is_reflex : Bool
  skel_node_id : Int
  mut prev_v : WaveVertex?
  mut next_v : WaveVertex?
  in_edge : KineticEdge
  mut out_edge : KineticEdge
  mut alive : Bool
  mut gen : Int
}

pub struct SkelNode {
  id : Int
  pos : Vec2
  height : Double
}

pub struct SkelArc {
  u : Int
  v : Int
  is_ridge : Bool
}

pub enum SkelEventKind {
  EdgeCollapse(WaveVertex, WaveVertex, Int, Int)
  SplitEvent(WaveVertex, KineticEdge, Int)
}

pub struct SkelEvent {
  time : Double
  priority_bias : Double
  seq : Int
  kind : SkelEventKind
}

pub impl Eq for SkelEvent with equal(self, other) {
  self.seq == other.seq
}

pub impl Compare for SkelEvent with compare(self, other) {
  if self.time < other.time {
    1
  } else if self.time > other.time {
    -1
  } else if self.priority_bias < other.priority_bias {
    1
  } else if self.priority_bias > other.priority_bias {
    -1
  } else if self.seq < other.seq {
    1
  } else if self.seq > other.seq {
    -1
  } else {
    0
  }
}

pub struct StraightSkeleton {
  nodes : Array[SkelNode]
  arcs : Array[SkelArc]
  mgraph : MotorcycleGraph
}

fn WaveVertex::pos_at(self : WaveVertex, t : Double) -> Vec2 {
  self.pos0.add(self.vel.scale(t - self.t0))
}

fn WaveVertex::origin_at_zero(self : WaveVertex) -> Vec2 {
  self.pos0.sub(self.vel.scale(self.t0))
}

fn wv_next(v : WaveVertex) -> WaveVertex {
  match v.next_v {
    Some(n) => n
    None => v
  }
}

fn wv_prev(v : WaveVertex) -> WaveVertex {
  match v.prev_v {
    Some(p) => p
    None => v
  }
}

/// Tail-recursive ring counter around a WaveVertex loop.
fn count_ring_tail(start : WaveVertex, cur : WaveVertex, acc : Int) -> Int {
  if acc > 512 {
    return acc
  }
  let nxt = wv_next(cur)
  if nxt.id == start.id {
    acc
  } else {
    count_ring_tail(start, nxt, acc + 1)
  }
}

fn ring_length(v : WaveVertex) -> Int {
  count_ring_tail(v, v, 1)
}

fn compute_edge_collapse_time(u : WaveVertex, v : WaveVertex) -> Double? {
  let e = u.out_edge
  let pu0 = u.origin_at_zero()
  let pv0 = v.origin_at_zero()
  let l0 = pv0.sub(pu0).dot(e.dir)
  let dl = v.vel.sub(u.vel).dot(e.dir)
  if dl >= -1.0e-11 {
    return None
  }
  let t = -l0 / dl
  let t_min = if u.t0 > v.t0 { u.t0 } else { v.t0 }
  if t >= t_min - 1.0e-8 && t < 1.0e9 {
    Some(if t < t_min { t_min } else { t })
  } else {
    None
  }
}

fn compute_split_time(r : WaveVertex, e : KineticEdge) -> Double? {
  let denom = r.vel.dot(e.normal) - 1.0
  if denom >= -1.0e-10 {
    return None
  }
  let pr0 = r.origin_at_zero()
  let numer = e.p0.sub(pr0).dot(e.normal)
  // Solve (pr0 - e.p0).normal + t * (r.vel.normal - 1) = 0
  let t = -numer / denom
  if t >= r.t0 - 1.0e-8 && t < 1.0e9 {
    Some(if t < r.t0 { r.t0 } else { t })
  } else {
    None
  }
}

fn find_edge_endpoints_in_ring(
  active_verts : Array[WaveVertex],
  e : KineticEdge,
) -> (WaveVertex, WaveVertex)? {
  for i = 0; i < active_verts.length(); i = i + 1 {
    let v = active_verts[i]
    if v.alive && v.out_edge.id == e.id {
      let nxt = wv_next(v)
      if nxt.alive {
        return Some((v, nxt))
      }
    }
  }
  None
}

pub fn build_straight_skeleton(
  rings : Array[Array[Vec2]],
) -> StraightSkeleton {
  let mgraph = build_motorcycle_graph(rings)
  let nodes : Array[SkelNode] = []
  let arcs : Array[SkelArc] = []
  let active_edges : Array[KineticEdge] = []
  let all_verts : Array[WaveVertex] = []

  // Map reflex motorcycle origin -> crash_time for split-event tie-breaking
  let reflex_crash : @hashmap.HashMap[Int, Double] = @hashmap.from_array([])
  for i = 0; i < mgraph.motorcycles.length(); i = i + 1 {
    let m = mgraph.motorcycles[i]
    let key = ((m.origin.x * 1000.0).round().to_int() << 16) ^
      (m.origin.y * 1000.0).round().to_int()
    reflex_crash.set(key, m.crash_time)
  }

  let mut next_v_id = 0
  let mut next_e_id = 0

  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    let n = ring.length()
    let ring_edges : Array[KineticEdge] = []
    for i = 0; i < n; i = i + 1 {
      let a = ring[i]
      let b = ring[(i + 1) % n]
      let dir = b.sub(a).norm()
      let ke : KineticEdge = {
        id: next_e_id,
        p0: a,
        dir,
        normal: inward_normal(dir),
        alive: true,
      }
      next_e_id += 1
      ring_edges.push(ke)
      active_edges.push(ke)
    }

    let ring_verts : Array[WaveVertex] = []
    for i = 0; i < n; i = i + 1 {
      let in_e = ring_edges[(i + n - 1) % n]
      let out_e = ring_edges[i]
      let (vel, is_reflex) = compute_bisector(in_e.dir, out_e.dir)
      let p = ring[i]
      let nid = nodes.length()
      nodes.push({ id: nid, pos: p, height: 0.0 })
      let wv : WaveVertex = {
        id: next_v_id,
        pos0: p,
        t0: 0.0,
        vel,
        is_reflex,
        skel_node_id: nid,
        prev_v: None,
        next_v: None,
        in_edge: in_e,
        out_edge: out_e,
        alive: true,
        gen: 0,
      }
      next_v_id += 1
      ring_verts.push(wv)
      all_verts.push(wv)
    }

    for i = 0; i < n; i = i + 1 {
      ring_verts[i].prev_v = Some(ring_verts[(i + n - 1) % n])
      ring_verts[i].next_v = Some(ring_verts[(i + 1) % n])
    }
  }

  let pq : @priority_queue.PriorityQueue[SkelEvent] = @priority_queue.from_array([],
  )
  let mut seq = 0

  let push_vertex_events = fn(v : WaveVertex) {
    if !v.alive {
      return
    }
    let nxt = wv_next(v)
    if nxt.alive {
      match compute_edge_collapse_time(v, nxt) {
        Some(t) => {
          seq += 1
          pq.push({
            time: t,
            priority_bias: 0.0,
            seq,
            kind: EdgeCollapse(v, nxt, v.gen, nxt.gen),
          })
        }
        None => ()
      }
    }
    if v.is_reflex {
      let key = ((v.pos0.x * 1000.0).round().to_int() << 16) ^
        (v.pos0.y * 1000.0).round().to_int()
      let bias = match reflex_crash.get(key) {
        Some(ct) => ct
        None => 0.0
      }
      for j = 0; j < active_edges.length(); j = j + 1 {
        let e = active_edges[j]
        if !e.alive || e.id == v.in_edge.id || e.id == v.out_edge.id {
          continue
        }
        match compute_split_time(v, e) {
          Some(t) => {
            seq += 1
            pq.push({
              time: t,
              priority_bias: bias,
              seq,
              kind: SplitEvent(v, e, v.gen),
            })
          }
          None => ()
        }
      }
    }
  }

  for i = 0; i < all_verts.length(); i = i + 1 {
    push_vertex_events(all_verts[i])
  }

  let mut steps = 0
  while !pq.is_empty() && steps < 4096 {
    steps += 1
    let ev = match pq.pop() {
      Some(e) => e
      None => break
    }
    match ev.kind {
      EdgeCollapse(u, v, gu, gv) => {
        if !u.alive || !v.alive || u.gen != gu || v.gen != gv {
          continue
        }
        if wv_next(u).id != v.id {
          continue
        }
        let rlen = ring_length(u)
        if rlen <= 2 {
          let c = u.pos_at(ev.time)
          let nid = nodes.length()
          nodes.push({ id: nid, pos: c, height: ev.time })
          arcs.push({ u: u.skel_node_id, v: nid, is_ridge: false })
          arcs.push({ u: v.skel_node_id, v: nid, is_ridge: true })
          u.alive = false
          v.alive = false
          u.out_edge.alive = false
          v.out_edge.alive = false
          continue
        }
        if rlen == 3 {
          let w = wv_next(v)
          let c = u.pos_at(ev.time)
          let nid = nodes.length()
          nodes.push({ id: nid, pos: c, height: ev.time })
          arcs.push({ u: u.skel_node_id, v: nid, is_ridge: false })
          arcs.push({ u: v.skel_node_id, v: nid, is_ridge: false })
          arcs.push({ u: w.skel_node_id, v: nid, is_ridge: false })
          u.alive = false
          v.alive = false
          w.alive = false
          u.out_edge.alive = false
          v.out_edge.alive = false
          w.out_edge.alive = false
          continue
        }

        let c = u.pos_at(ev.time)
        let nid = nodes.length()
        nodes.push({ id: nid, pos: c, height: ev.time })
        arcs.push({ u: u.skel_node_id, v: nid, is_ridge: false })
        arcs.push({ u: v.skel_node_id, v: nid, is_ridge: false })

        let up = wv_prev(u)
        let vn = wv_next(v)
        let (vel, is_ref) = compute_bisector(u.in_edge.dir, v.out_edge.dir)
        let mv : WaveVertex = {
          id: next_v_id,
          pos0: c,
          t0: ev.time,
          vel,
          is_reflex: is_ref,
          skel_node_id: nid,
          prev_v: Some(up),
          next_v: Some(vn),
          in_edge: u.in_edge,
          out_edge: v.out_edge,
          alive: true,
          gen: 0,
        }
        next_v_id += 1
        up.next_v = Some(mv)
        vn.prev_v = Some(mv)
        u.alive = false
        v.alive = false
        u.gen += 1
        v.gen += 1
        u.out_edge.alive = false
        all_verts.push(mv)

        // Schedule new events for mv and its predecessor up
        push_vertex_events(up)
        push_vertex_events(mv)
      }
      SplitEvent(r, e, gr) => {
        if !r.alive || !e.alive || r.gen != gr {
          continue
        }
        let (ea, eb) = match find_edge_endpoints_in_ring(all_verts, e) {
          Some(pair) => pair
          None => continue
        }
        if ea.id == r.id || eb.id == r.id {
          continue
        }
        let c = r.pos_at(ev.time)
        let pa = ea.pos_at(ev.time)
        let pb = eb.pos_at(ev.time)
        let ab = pb.sub(pa)
        let ab_len2 = ab.len2()
        if ab_len2 < 1.0e-14 {
          continue
        }
        let alpha = c.sub(pa).dot(ab) / ab_len2
        if alpha <= 1.0e-6 || alpha >= 1.0 - 1.0e-6 {
          continue
        }

        // Split occurs! Record node & arc
        let nid = nodes.length()
        nodes.push({ id: nid, pos: c, height: ev.time })
        arcs.push({ u: r.skel_node_id, v: nid, is_ridge: true })

        let rp = wv_prev(r)
        let rn = wv_next(r)
        r.alive = false
        r.gen += 1

        // Two sub-vertices at split point c:
        // s1 receives r.in_edge and goes onto e (toward eb)
        let (vel1, ref1) = compute_bisector(r.in_edge.dir, e.dir)
        let s1 : WaveVertex = {
          id: next_v_id,
          pos0: c,
          t0: ev.time,
          vel: vel1,
          is_reflex: ref1,
          skel_node_id: nid,
          prev_v: Some(rp),
          next_v: Some(eb),
          in_edge: r.in_edge,
          out_edge: e,
          alive: true,
          gen: 0,
        }
        next_v_id += 1
        rp.next_v = Some(s1)
        eb.prev_v = Some(s1)
        all_verts.push(s1)

        // s2 comes from e (ea -> s2) and leaves on r.out_edge (toward rn)
        let e_split : KineticEdge = {
          id: next_e_id,
          p0: e.p0,
          dir: e.dir,
          normal: e.normal,
          alive: true,
        }
        next_e_id += 1
        active_edges.push(e_split)
        ea.out_edge = e_split

        let (vel2, ref2) = compute_bisector(e_split.dir, r.out_edge.dir)
        let s2 : WaveVertex = {
          id: next_v_id,
          pos0: c,
          t0: ev.time,
          vel: vel2,
          is_reflex: ref2,
          skel_node_id: nid,
          prev_v: Some(ea),
          next_v: Some(rn),
          in_edge: e_split,
          out_edge: r.out_edge,
          alive: true,
          gen: 0,
        }
        next_v_id += 1
        ea.next_v = Some(s2)
        rn.prev_v = Some(s2)
        all_verts.push(s2)

        push_vertex_events(rp)
        push_vertex_events(s1)
        push_vertex_events(ea)
        push_vertex_events(s2)
      }
    }
  }

  { nodes, arcs, mgraph }
}

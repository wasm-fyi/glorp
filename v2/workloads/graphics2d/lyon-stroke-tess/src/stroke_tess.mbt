pub enum LineCap {
  Butt
  Square
  Round
}

pub enum LineJoin {
  Miter(Double)
  Bevel
  Round
}

pub struct StrokeOptions {
  width : Double
  cap : LineCap
  join : LineJoin
}

fn unit_normal(a : Pt, b : Pt) -> (Pt, Pt) {
  let dx = b.x - a.x
  let dy = b.y - a.y
  let len = (dx * dx + dy * dy).sqrt()
  if len <= 1.0e-9 {
    return ({ x: 1.0, y: 0.0 }, { x: 0.0, y: 1.0 })
  }
  let tx = dx / len
  let ty = dy / len
  ({ x: tx, y: ty }, { x: -ty, y: tx })
}

fn emit_round_fan(
  mesh : MeshBuffer,
  center : Pt,
  r : Double,
  a0 : Double,
  a1_in : Double,
  ccw : Bool,
  steps : Int,
) -> Unit {
  let pi2 = 6.28318530717958647692
  let mut a1 = a1_in
  if ccw {
    while a1 < a0 {
      a1 = a1 + pi2
    }
  } else {
    while a1 > a0 {
      a1 = a1 - pi2
    }
  }
  let vc = mesh.push_vertex(center)
  let mut prev = mesh.push_vertex({
    x: center.x + r * cos_approx(a0),
    y: center.y + r * sin_approx(a0),
  })
  for i = 1; i <= steps; i = i + 1 {
    let t = i.to_double() / steps.to_double()
    let ang = a0 + (a1 - a0) * t
    let curr = mesh.push_vertex({
      x: center.x + r * cos_approx(ang),
      y: center.y + r * sin_approx(ang),
    })
    if ccw {
      mesh.push_tri(vc, prev, curr)
    } else {
      mesh.push_tri(vc, curr, prev)
    }
    prev = curr
  }
}

fn emit_cap(
  mesh : MeshBuffer,
  p : Pt,
  tan : Pt,
  nrm : Pt,
  hw : Double,
  cap : LineCap,
  is_end : Bool,
) -> Unit {
  let dir = if is_end { 1.0 } else { -1.0 }
  let tx = tan.x * dir
  let ty = tan.y * dir
  match cap {
    Butt => ()
    Square => {
      let l0 = mesh.push_vertex({ x: p.x + nrm.x * hw, y: p.y + nrm.y * hw })
      let r0 = mesh.push_vertex({ x: p.x - nrm.x * hw, y: p.y - nrm.y * hw })
      let l1 = mesh.push_vertex({ x: p.x + nrm.x * hw + tx * hw, y: p.y + nrm.y * hw + ty * hw })
      let r1 = mesh.push_vertex({ x: p.x - nrm.x * hw + tx * hw, y: p.y - nrm.y * hw + ty * hw })
      mesh.push_tri(l0, r0, r1)
      mesh.push_tri(l0, r1, l1)
    }
    Round => {
      let a_nrm = atan2_approx(nrm.y, nrm.x)
      let a_opp = atan2_approx(-nrm.y, -nrm.x)
      let cross = nrm.x * ty - nrm.y * tx
      emit_round_fan(mesh, p, hw, a_nrm, a_opp, cross < 0.0, 6)
    }
  }
}

fn emit_join(
  mesh : MeshBuffer,
  p : Pt,
  t0 : Pt,
  n0 : Pt,
  t1 : Pt,
  n1 : Pt,
  hw : Double,
  join : LineJoin,
) -> Unit {
  let cross = t0.x * t1.y - t0.y * t1.x
  if cross.abs() < 1.0e-6 {
    return
  }
  // Outer normal side depends on turn direction
  let left_turn = cross > 0.0
  let s = if left_turn { -1.0 } else { 1.0 }
  let o0 : Pt = { x: n0.x * s, y: n0.y * s }
  let o1 : Pt = { x: n1.x * s, y: n1.y * s }

  let vc = mesh.push_vertex(p)
  let v0 = mesh.push_vertex({ x: p.x + o0.x * hw, y: p.y + o0.y * hw })
  let v1 = mesh.push_vertex({ x: p.x + o1.x * hw, y: p.y + o1.y * hw })

  match join {
    Bevel => {
      mesh.push_tri(vc, v0, v1)
    }
    Miter(limit) => {
      let mx = o0.x + o1.x
      let my = o0.y + o1.y
      let mlen = (mx * mx + my * my).sqrt()
      if mlen > 1.0e-6 {
        let nx = mx / mlen
        let ny = my / mlen
        let dot = nx * o0.x + ny * o0.y
        if dot > 1.0e-5 && (1.0 / dot) <= limit {
          let miter_len = hw / dot
          let vm = mesh.push_vertex({ x: p.x + nx * miter_len, y: p.y + ny * miter_len })
          mesh.push_tri(vc, v0, vm)
          mesh.push_tri(vc, vm, v1)
          return
        }
      }
      mesh.push_tri(vc, v0, v1)
    }
    Round => {
      let a0 = atan2_approx(o0.y, o0.x)
      let a1 = atan2_approx(o1.y, o1.x)
      emit_round_fan(mesh, p, hw, a0, a1, !left_turn, 5)
    }
  }
}

pub fn tessellate_stroke(
  subs : Array[Subpath],
  opts : StrokeOptions,
) -> MeshBuffer {
  let mesh = MeshBuffer::new()
  let hw = opts.width * 0.5

  for s = 0; s < subs.length(); s = s + 1 {
    let pts = subs[s].pts
    let n = pts.length()
    if n < 2 {
      continue
    }
    let seg_count = if subs[s].closed { n } else { n - 1 }
    let tans : Array[Pt] = []
    let nrms : Array[Pt] = []

    for i = 0; i < seg_count; i = i + 1 {
      let a = pts[i]
      let b = pts[(i + 1) % n]
      let (t, nrm) = unit_normal(a, b)
      tans.push(t)
      nrms.push(nrm)

      // Emit segment quad
      let l0 = mesh.push_vertex({ x: a.x + nrm.x * hw, y: a.y + nrm.y * hw })
      let r0 = mesh.push_vertex({ x: a.x - nrm.x * hw, y: a.y - nrm.y * hw })
      let l1 = mesh.push_vertex({ x: b.x + nrm.x * hw, y: b.y + nrm.y * hw })
      let r1 = mesh.push_vertex({ x: b.x - nrm.x * hw, y: b.y - nrm.y * hw })
      mesh.push_tri(l0, r0, r1)
      mesh.push_tri(l0, r1, l1)
    }

    // Emit joins
    let join_start = if subs[s].closed { 0 } else { 1 }
    let join_end = if subs[s].closed { seg_count } else { seg_count }
    for j = join_start; j < join_end; j = j + 1 {
      let prev_seg = (j + seg_count - 1) % seg_count
      emit_join(
        mesh,
        pts[j % n],
        tans[prev_seg],
        nrms[prev_seg],
        tans[j],
        nrms[j],
        hw,
        opts.join,
      )
    }

    // Emit caps for open subpaths
    if !subs[s].closed {
      emit_cap(mesh, pts[0], tans[0], nrms[0], hw, opts.cap, false)
      emit_cap(
        mesh,
        pts[n - 1],
        tans[seg_count - 1],
        nrms[seg_count - 1],
        hw,
        opts.cap,
        true,
      )
    }
  }
  mesh
}

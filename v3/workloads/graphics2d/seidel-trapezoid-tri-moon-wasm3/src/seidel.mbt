pub struct Pt {
  x : Double
  y : Double
}

pub fn pt_eq(a : Pt, b : Pt) -> Bool {
  (a.x - b.x).abs() < 1.0e-9 && (a.y - b.y).abs() < 1.0e-9
}

// Lexicographic y-then-x ordering for Seidel general position tie-breaking
pub fn pt_gt(a : Pt, b : Pt) -> Bool {
  if (a.y - b.y).abs() > 1.0e-9 {
    a.y > b.y
  } else {
    a.x > b.x + 1.0e-9
  }
}

pub struct Seg {
  v0 : Pt // upper endpoint (hi)
  v1 : Pt // lower endpoint (lo)
  mut is_inserted : Bool
}

pub struct Trap {
  mut lseg : Int
  mut rseg : Int
  mut hi : Pt
  mut lo : Pt
  mut u0 : Int
  mut u1 : Int
  mut d0 : Int
  mut d1 : Int
  mut sinks : Array[Int]
  mut state : Int // 1 = valid, 0 = merged/deleted
  mut inside : Bool
}

// Query DAG node: kind 1 = X (segment), 2 = Y (vertex), 3 = SINK (trapezoid)
pub struct QNode {
  mut kind : Int
  mut yval : Pt
  mut segnum : Int
  mut trnum : Int
  mut left : Int
  mut right : Int
}

pub struct SeidelCtx {
  segs : Array[Seg]
  traps : Array[Trap]
  nodes : Array[QNode]
  mut root : Int
}

const S_LEFT : Int = 1
const S_RIGHT : Int = 2
const T_X : Int = 1
const T_Y : Int = 2
const T_SINK : Int = 3
const ST_VALID : Int = 1

fn new_qnode(ctx : SeidelCtx) -> Int {
  let idx = ctx.nodes.length()
  ctx.nodes.push({
    kind: 0,
    yval: { x: 0.0, y: 0.0 },
    segnum: -1,
    trnum: -1,
    left: -1,
    right: -1,
  })
  idx
}

fn clone_trap(t : Trap) -> Trap {
  {
    lseg: t.lseg,
    rseg: t.rseg,
    hi: t.hi,
    lo: t.lo,
    u0: t.u0,
    u1: t.u1,
    d0: t.d0,
    d1: t.d1,
    sinks: t.sinks.copy(),
    state: t.state,
    inside: t.inside,
  }
}

fn new_trap(ctx : SeidelCtx) -> Int {
  let idx = ctx.traps.length()
  ctx.traps.push({
    lseg: -1,
    rseg: -1,
    hi: { x: 0.0, y: 1.0e12 },
    lo: { x: 0.0, y: -1.0e12 },
    u0: -1,
    u1: -1,
    d0: -1,
    d1: -1,
    sinks: [],
    state: ST_VALID,
    inside: false,
  })
  idx
}

fn cross2(a : Pt, b : Pt, c : Pt) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

// Returns true if point v is strictly to the left of segment s (oriented lo -> hi)
fn is_left_of(ctx : SeidelCtx, segnum : Int, v : Pt) -> Bool {
  let s = ctx.segs[segnum]
  let area = cross2(s.v1, s.v0, v)
  if area.abs() > 1.0e-11 {
    area > 0.0
  } else {
    // Lexicographic tie-breaking when v lies on segment line
    if (s.v0.y - s.v1.y).abs() < 1.0e-9 {
      v.y > s.v0.y
    } else {
      v.x < s.v0.x
    }
  }
}

fn is_collinear_on(ctx : SeidelCtx, segnum : Int, v : Pt) -> Bool {
  let s = ctx.segs[segnum]
  cross2(s.v1, s.v0, v).abs() <= 1.0e-11
}

fn locate_endpoint(ctx : SeidelCtx, v : Pt, vo : Pt, r : Int) -> Int {
  let mut cur = r
  let mut steps = 0
  while steps < 20000 {
    steps = steps + 1
    let n = ctx.nodes[cur]
    if n.kind == T_SINK {
      return n.trnum
    } else if n.kind == T_Y {
      if pt_gt(v, n.yval) {
        cur = n.right
      } else if pt_eq(v, n.yval) {
        if pt_gt(vo, n.yval) {
          cur = n.right
        } else {
          cur = n.left
        }
      } else {
        cur = n.left
      }
    } else {
      if is_collinear_on(ctx, n.segnum, v) {
        if is_left_of(ctx, n.segnum, vo) {
          cur = n.left
        } else {
          cur = n.right
        }
      } else if is_left_of(ctx, n.segnum, v) {
        cur = n.left
      } else {
        cur = n.right
      }
    }
  }
  0
}

fn replace_up_ref(ctx : SeidelCtx, child : Int, old_p : Int, new_p : Int) -> Unit {
  if child < 0 { return }
  if ctx.traps[child].u0 == old_p { ctx.traps[child].u0 = new_p }
  if ctx.traps[child].u1 == old_p { ctx.traps[child].u1 = new_p }
}

fn replace_down_ref(ctx : SeidelCtx, parent : Int, old_c : Int, new_c : Int) -> Unit {
  if parent < 0 { return }
  if ctx.traps[parent].d0 == old_c { ctx.traps[parent].d0 = new_c }
  if ctx.traps[parent].d1 == old_c { ctx.traps[parent].d1 = new_c }
}

fn split_horizontal(ctx : SeidelCtx, tr : Int, pt : Pt, segnum : Int) -> (Int, Int) {
  let t_lo = new_trap(ctx)
  ctx.traps[t_lo] = clone_trap(ctx.traps[tr])
  ctx.traps[tr].lo = pt
  ctx.traps[t_lo].hi = pt

  ctx.traps[tr].d0 = t_lo
  ctx.traps[tr].d1 = -1
  ctx.traps[t_lo].u0 = tr
  ctx.traps[t_lo].u1 = -1

  replace_up_ref(ctx, ctx.traps[t_lo].d0, tr, t_lo)
  replace_up_ref(ctx, ctx.traps[t_lo].d1, tr, t_lo)

  let i_hi = new_qnode(ctx)
  let i_lo = new_qnode(ctx)
  ctx.nodes[i_hi].kind = T_SINK
  ctx.nodes[i_hi].trnum = tr
  ctx.nodes[i_lo].kind = T_SINK
  ctx.nodes[i_lo].trnum = t_lo

  for i = 0; i < ctx.traps[tr].sinks.length(); i = i + 1 {
    let sk = ctx.traps[tr].sinks[i]
    ctx.nodes[sk].kind = T_Y
    ctx.nodes[sk].yval = pt
    ctx.nodes[sk].segnum = segnum
    ctx.nodes[sk].left = i_lo
    ctx.nodes[sk].right = i_hi
  }

  ctx.traps[tr].sinks = [i_hi]
  ctx.traps[t_lo].sinks = [i_lo]
  (tr, t_lo)
}

fn merge_trapezoids(
  ctx : SeidelCtx,
  segnum : Int,
  tfirst : Int,
  tlast : Int,
  side : Int
) -> Unit {
  if tfirst < 0 || tlast < 0 || tfirst == tlast {
    return
  }
  let mut t = tfirst
  let mut steps = 0
  while t >= 0 && t != tlast && pt_gt(ctx.traps[t].lo, ctx.traps[tlast].lo) && steps < 20000 {
    steps = steps + 1
    let d0 = ctx.traps[t].d0
    let d1 = ctx.traps[t].d1
    let tnext = if side == S_LEFT {
      if d0 >= 0 && ctx.traps[d0].rseg == segnum { d0 }
      else if d1 >= 0 && ctx.traps[d1].rseg == segnum { d1 }
      else { -1 }
    } else {
      if d0 >= 0 && ctx.traps[d0].lseg == segnum { d0 }
      else if d1 >= 0 && ctx.traps[d1].lseg == segnum { d1 }
      else { -1 }
    }
    if tnext < 0 || tnext == t {
      break
    }
    if ctx.traps[t].lseg == ctx.traps[tnext].lseg &&
       ctx.traps[t].rseg == ctx.traps[tnext].rseg {
      for i = 0; i < ctx.traps[tnext].sinks.length(); i = i + 1 {
        let sk_next = ctx.traps[tnext].sinks[i]
        ctx.nodes[sk_next].trnum = t
        ctx.traps[t].sinks.push(sk_next)
      }
      let nd0 = ctx.traps[tnext].d0
      let nd1 = ctx.traps[tnext].d1
      ctx.traps[t].d0 = nd0
      ctx.traps[t].d1 = nd1
      replace_up_ref(ctx, nd0, tnext, t)
      replace_up_ref(ctx, nd1, tnext, t)
      ctx.traps[t].lo = ctx.traps[tnext].lo
      ctx.traps[tnext].state = 0
      if tnext == tlast {
        break
      }
    } else {
      t = tnext
    }
  }
}

fn add_segment(ctx : SeidelCtx, segnum : Int) -> Unit {
  let s = ctx.segs[segnum]
  let mut tfirst = locate_endpoint(ctx, s.v0, s.v1, ctx.root)
  let mut tlast = locate_endpoint(ctx, s.v1, s.v0, ctx.root)

  if !pt_eq(ctx.traps[tfirst].hi, s.v0) {
    let (_, t_lo) = split_horizontal(ctx, tfirst, s.v0, segnum)
    if tfirst == tlast {
      tlast = t_lo
    }
    tfirst = t_lo
  }

  if !pt_eq(ctx.traps[tlast].lo, s.v1) {
    let (t_hi, _) = split_horizontal(ctx, tlast, s.v1, segnum)
    tlast = t_hi
  }

  let tf = tfirst
  let tl = tlast
  let mut t = tf
  let mut t_sav = -1
  let mut tn_sav = -1
  let mut trifirst = -1
  let mut trilast = -1
  let mut first_iter = true
  let mut prev_went_left = true
  let mut steps = 0

  while t >= 0 && (pt_gt(ctx.traps[t].lo, ctx.traps[tl].lo) || t == tl) && steps < 20000 {
    steps = steps + 1
    let is_last = t == tl
    let orig_d0 = ctx.traps[t].d0
    let orig_d1 = ctx.traps[t].d1
    let orig_u0 = ctx.traps[t].u0
    let orig_u1 = ctx.traps[t].u1

    // Choose which lower neighbor segnum threads into if not last
    let mut tnext = -1
    let mut went_left = true
    if !is_last {
      if orig_d0 >= 0 && orig_d1 < 0 {
        tnext = orig_d0
        went_left = true
      } else if orig_d1 >= 0 && orig_d0 < 0 {
        tnext = orig_d1
        went_left = false
      } else if orig_d0 >= 0 && orig_d1 >= 0 {
        if is_left_of(ctx, segnum, ctx.traps[t].lo) {
          tnext = orig_d1
          went_left = false
        } else {
          tnext = orig_d0
          went_left = true
        }
      }
    }

    let t_new = new_trap(ctx)
    ctx.traps[t_new] = clone_trap(ctx.traps[t])
    ctx.traps[t].rseg = segnum
    ctx.traps[t_new].lseg = segnum

    // Split DAG sinks into X-node
    let i_l = new_qnode(ctx)
    let i_r = new_qnode(ctx)
    ctx.nodes[i_l].kind = T_SINK
    ctx.nodes[i_l].trnum = t
    ctx.nodes[i_r].kind = T_SINK
    ctx.nodes[i_r].trnum = t_new

    for i = 0; i < ctx.traps[t].sinks.length(); i = i + 1 {
      let sk = ctx.traps[t].sinks[i]
      ctx.nodes[sk].kind = T_X
      ctx.nodes[sk].segnum = segnum
      ctx.nodes[sk].left = i_l
      ctx.nodes[sk].right = i_r
    }

    ctx.traps[t].sinks = [i_l]
    ctx.traps[t_new].sinks = [i_r]

    // Wire upward links
    if first_iter {
      trifirst = t
      trilast = t_new
      first_iter = false

      if orig_u0 >= 0 && orig_u1 >= 0 {
        ctx.traps[t].u0 = orig_u0
        ctx.traps[t].u1 = -1
        ctx.traps[t_new].u0 = orig_u1
        ctx.traps[t_new].u1 = -1
        replace_down_ref(ctx, orig_u1, t, t_new)
      } else if orig_u0 >= 0 {
        if ctx.traps[orig_u0].d0 == t && ctx.traps[orig_u0].d1 < 0 {
          ctx.traps[t].u0 = orig_u0
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = orig_u0
          ctx.traps[t_new].u1 = -1
          ctx.traps[orig_u0].d1 = t_new
        } else if ctx.traps[orig_u0].d1 == t && ctx.traps[orig_u0].d0 < 0 {
          ctx.traps[t].u0 = orig_u0
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = orig_u0
          ctx.traps[t_new].u1 = -1
          ctx.traps[orig_u0].d0 = t
          ctx.traps[orig_u0].d1 = t_new
        } else if ctx.traps[orig_u0].d0 == t {
          // orig_u0.d1 is another trapezoid to the right
          ctx.traps[t].u0 = orig_u0
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = -1
          ctx.traps[t_new].u1 = -1
        } else {
          // orig_u0.d0 is another trapezoid to the left, orig_u0.d1 == t
          ctx.traps[t].u0 = -1
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = orig_u0
          ctx.traps[t_new].u1 = -1
          ctx.traps[orig_u0].d1 = t_new
        }
      }
    } else {
      // Subsequent iteration: connect upward to t_sav and tn_sav
      if prev_went_left {
        if orig_u0 == t_sav {
          ctx.traps[t].u0 = t_sav
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = tn_sav
          ctx.traps[t_new].u1 = orig_u1
          replace_down_ref(ctx, orig_u1, t, t_new)
        } else {
          ctx.traps[t].u0 = orig_u0
          ctx.traps[t].u1 = t_sav
          ctx.traps[t_new].u0 = tn_sav
          ctx.traps[t_new].u1 = -1
        }
        replace_down_ref(ctx, tn_sav, t, t_new)
      } else {
        // replace_up_ref had replaced t_sav with tn_sav inside t!
        if orig_u0 == tn_sav {
          ctx.traps[t].u0 = t_sav
          ctx.traps[t].u1 = -1
          ctx.traps[t_new].u0 = tn_sav
          ctx.traps[t_new].u1 = orig_u1
          replace_down_ref(ctx, orig_u1, t, t_new)
        } else {
          ctx.traps[t].u0 = orig_u0
          ctx.traps[t].u1 = t_sav
          ctx.traps[t_new].u0 = tn_sav
          ctx.traps[t_new].u1 = -1
        }
        replace_down_ref(ctx, tn_sav, t, t_new)
      }
    }

    // Wire downward links
    if is_last {
      if orig_d0 >= 0 && orig_d1 >= 0 {
        ctx.traps[t].d0 = orig_d0
        ctx.traps[t].d1 = -1
        ctx.traps[t_new].d0 = orig_d1
        ctx.traps[t_new].d1 = -1
        replace_up_ref(ctx, orig_d1, t, t_new)
      } else if orig_d0 >= 0 {
        if ctx.traps[orig_d0].u0 == t && ctx.traps[orig_d0].u1 < 0 {
          ctx.traps[t].d0 = orig_d0
          ctx.traps[t].d1 = -1
          ctx.traps[t_new].d0 = orig_d0
          ctx.traps[t_new].d1 = -1
          ctx.traps[orig_d0].u1 = t_new
        } else if ctx.traps[orig_d0].u1 == t && ctx.traps[orig_d0].u0 < 0 {
          ctx.traps[t].d0 = orig_d0
          ctx.traps[t].d1 = -1
          ctx.traps[t_new].d0 = orig_d0
          ctx.traps[t_new].d1 = -1
          ctx.traps[orig_d0].u0 = t
          ctx.traps[orig_d0].u1 = t_new
        } else if ctx.traps[orig_d0].u0 == t {
          ctx.traps[t].d0 = orig_d0
          ctx.traps[t].d1 = -1
          ctx.traps[t_new].d0 = -1
          ctx.traps[t_new].d1 = -1
        } else {
          ctx.traps[t].d0 = -1
          ctx.traps[t].d1 = -1
          ctx.traps[t_new].d0 = orig_d0
          ctx.traps[t_new].d1 = -1
          ctx.traps[orig_d0].u1 = t_new
        }
      }
      break
    } else {
      if orig_d0 >= 0 && orig_d1 >= 0 {
        if went_left {
          // segnum entered orig_d0; orig_d1 remains under t_new
          ctx.traps[t].d0 = orig_d0
          ctx.traps[t].d1 = -1
          ctx.traps[t_new].d0 = orig_d0
          ctx.traps[t_new].d1 = orig_d1
          replace_up_ref(ctx, orig_d1, t, t_new)
        } else {
          // segnum entered orig_d1; orig_d0 remains under t
          ctx.traps[t].d0 = orig_d0
          ctx.traps[t].d1 = orig_d1
          ctx.traps[t_new].d0 = orig_d1
          ctx.traps[t_new].d1 = -1
          replace_up_ref(ctx, orig_d1, t, t_new)
        }
      } else {
        ctx.traps[t].d0 = tnext
        ctx.traps[t].d1 = -1
        ctx.traps[t_new].d0 = tnext
        ctx.traps[t_new].d1 = -1
      }
    }

    t_sav = t
    tn_sav = t_new
    prev_went_left = went_left
    t = tnext
  }

  ctx.segs[segnum].is_inserted = true
  merge_trapezoids(ctx, segnum, trifirst, t_sav, S_LEFT)
  merge_trapezoids(ctx, segnum, trilast, tn_sav, S_RIGHT)
}

fn mark_inside_traps(ctx : SeidelCtx) -> Unit {
  let n = ctx.traps.length()
  for i = 0; i < n; i = i + 1 {
    let tr = ctx.traps[i]
    if tr.state != ST_VALID || tr.lseg < 0 || tr.rseg < 0 {
      ctx.traps[i].inside = false
      continue
    }
    let ym = 0.5 * (tr.hi.y + tr.lo.y)
    let sl = ctx.segs[tr.lseg]
    let sr = ctx.segs[tr.rseg]
    let dyl = sl.v0.y - sl.v1.y
    let dyr = sr.v0.y - sr.v1.y
    if dyl.abs() < 1.0e-12 || dyr.abs() < 1.0e-12 {
      ctx.traps[i].inside = false
      continue
    }
    let xl = sl.v1.x + (sl.v0.x - sl.v1.x) * (ym - sl.v1.y) / dyl
    let xr = sr.v1.x + (sr.v0.x - sr.v1.x) * (ym - sr.v1.y) / dyr
    let xm = 0.5 * (xl + xr)
    let mut parity = false
    for j = 0; j < ctx.segs.length(); j = j + 1 {
      let s = ctx.segs[j]
      if (s.v0.y > ym) != (s.v1.y > ym) {
        let x_int = s.v1.x + (s.v0.x - s.v1.x) * (ym - s.v1.y) / (s.v0.y - s.v1.y)
        if xm < x_int {
          parity = !parity
        }
      }
    }
    ctx.traps[i].inside = parity
  }
}

pub fn build_seidel_trapezoidation(pts : Array[Pt], seed_in : UInt64) -> SeidelCtx {
  let n = pts.length()
  let segs : Array[Seg] = []
  for i = 0; i < n; i = i + 1 {
    let a = pts[i]
    let b = pts[(i + 1) % n]
    let (v0, v1) = if pt_gt(a, b) { (a, b) } else { (b, a) }
    segs.push({ v0, v1, is_inserted: false })
  }

  let ctx : SeidelCtx = { segs, traps: [], nodes: [], root: 0 }
  let t0 = new_trap(ctx)
  let r0 = new_qnode(ctx)
  ctx.nodes[r0].kind = T_SINK
  ctx.nodes[r0].trnum = t0
  ctx.traps[t0].sinks.push(r0)
  ctx.root = r0

  // Deterministic Fisher-Yates permutation of segment insertion order
  let perm : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    perm.push(i)
  }
  let mut rng = seed_in
  for i = n - 1; i > 0; i = i - 1 {
    rng = rng ^ (rng << 13)
    rng = rng ^ (rng >> 7)
    rng = rng ^ (rng << 17)
    let j = (rng % (i + 1).to_uint64()).to_int()
    let tmp = perm[i]
    perm[i] = perm[j]
    perm[j] = tmp
  }

  for i = 0; i < n; i = i + 1 {
    add_segment(ctx, perm[i])
  }
  mark_inside_traps(ctx)
  ctx
}

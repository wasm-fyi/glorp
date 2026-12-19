pub struct Region {
  id : Int
  mut area : Int
  mut sum_r : Int64
  mut sum_g : Int64
  mut sum_b : Int64
  mut sum_sq : Int64
  mut parent : Region?
  mut alive : Bool
  neighbors : Array[RagEdge]
}

pub struct RagEdge {
  u : Region
  v : Region
  mut boundary_len : Int
  cost : Int64
  mut valid : Bool
  seq_id : Int
}

impl Eq for RagEdge with equal(self, other) {
  self.seq_id == other.seq_id
}

impl Compare for RagEdge with compare(self, other) {
  // Inverted for min-heap behavior in MoonBit PriorityQueue
  if self.cost < other.cost {
    1
  } else if self.cost > other.cost {
    -1
  } else if self.seq_id < other.seq_id {
    1
  } else if self.seq_id > other.seq_id {
    -1
  } else {
    0
  }
}

pub enum QNode {
  QLeaf(Region)
  QInternal(QNode, QNode, QNode, QNode)
}

pub struct SplitContext {
  mut next_id : Int
  leaves : Array[Region]
  leaf_grid : FixedArray[Region?]
  w : Int
}

fn fill_leaf_grid(
  ctx : SplitContext,
  reg : Region,
  x : Int,
  y : Int,
  bw : Int,
  bh : Int,
) -> Unit {
  for yy = y; yy < y + bh; yy = yy + 1 {
    let row_off = yy * ctx.w
    for xx = x; xx < x + bw; xx = xx + 1 {
      ctx.leaf_grid[row_off + xx] = Some(reg)
    }
  }
}

pub fn build_quadtree(
  img : RgbImage,
  ctx : SplitContext,
  x : Int,
  y : Int,
  bw : Int,
  bh : Int,
  var_thresh : Int64,
  min_size : Int,
) -> QNode {
  let (sr, sg, sb, ssq, variance) = img.box_stats(x, y, bw, bh)
  if bw <= min_size || bh <= min_size || variance <= var_thresh {
    let id = ctx.next_id
    ctx.next_id = id + 1
    let reg : Region = {
      id,
      area: bw * bh,
      sum_r: sr,
      sum_g: sg,
      sum_b: sb,
      sum_sq: ssq,
      parent: None,
      alive: true,
      neighbors: [],
    }
    ctx.leaves.push(reg)
    fill_leaf_grid(ctx, reg, x, y, bw, bh)
    return QLeaf(reg)
  }

  let hw = bw / 2
  let hh = bh / 2
  let nw = build_quadtree(img, ctx, x, y, hw, hh, var_thresh, min_size)
  let ne = build_quadtree(img, ctx, x + hw, y, bw - hw, hh, var_thresh, min_size)
  let sw = build_quadtree(img, ctx, x, y + hh, hw, bh - hh, var_thresh, min_size)
  let se = build_quadtree(img, ctx, x + hw, y + hh, bw - hw, bh - hh, var_thresh, min_size)
  QInternal(nw, ne, sw, se)
}

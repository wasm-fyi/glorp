fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn count_tree_nodes(node : QNode) -> (Int, Int) {
  match node {
    QLeaf(_) => (1, 0)
    QInternal(nw, ne, sw, se) => {
      let (l1, i1) = count_tree_nodes(nw)
      let (l2, i2) = count_tree_nodes(ne)
      let (l3, i3) = count_tree_nodes(sw)
      let (l4, i4) = count_tree_nodes(se)
      (l1 + l2 + l3 + l4, 1 + i1 + i2 + i3 + i4)
    }
  }
}

fn run_segmentation(
  w : Int,
  h : Int,
  seed : UInt64,
  var_thresh : Int64,
  cost_thresh : Int64,
  min_regions : Int,
) -> UInt64 {
  let img = RgbImage::synth(w, h, seed)
  let ctx : SplitContext = {
    next_id: 0,
    leaves: [],
    leaf_grid: FixedArray::make(w * h, None),
    w,
  }
  let root = build_quadtree(img, ctx, 0, 0, w, h, var_thresh, 2)
  let (leaf_cnt, internal_cnt) = count_tree_nodes(root)
  let (live_regions, merges_done) = run_rag_merge(ctx, h, cost_thresh, min_regions)

  let mut digest = 14695981039346656037UL
  digest = fnv1a_u64(digest, leaf_cnt.to_uint64())
  digest = fnv1a_u64(digest, internal_cnt.to_uint64())
  digest = fnv1a_u64(digest, live_regions.to_uint64())
  digest = fnv1a_u64(digest, merges_done.to_uint64())

  // Compute boundary pixels and quantized region mean reconstruction MSE
  let mut boundary_px = 0
  let mut mse_sum = 0L
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let reg = match ctx.leaf_grid[y * w + x] {
        Some(r) => find_rep(r)
        None => continue
      }
      let mr = (reg.sum_r / reg.area.to_int64()).to_int()
      let mg = (reg.sum_g / reg.area.to_int64()).to_int()
      let mb = (reg.sum_b / reg.area.to_int64()).to_int()
      let idx = y * w + x
      let dr = img.r[idx] - mr
      let dg = img.g[idx] - mg
      let db = img.b[idx] - mb
      mse_sum = mse_sum + (dr * dr + dg * dg + db * db).to_int64()

      if x + 1 < w {
        match ctx.leaf_grid[y * w + (x + 1)] {
          Some(rr) => if find_rep(rr).id != reg.id { boundary_px = boundary_px + 1 }
          None => ()
        }
      }
      if y + 1 < h {
        match ctx.leaf_grid[(y + 1) * w + x] {
          Some(dr_reg) =>
            if find_rep(dr_reg).id != reg.id {
              boundary_px = boundary_px + 1
            }
          None => ()
        }
      }
    }
  }
  digest = fnv1a_u64(digest, boundary_px.to_uint64())
  digest = fnv1a_u64(digest, mse_sum.reinterpret_as_uint64())
  for reg in ctx.leaves {
    if reg.alive {
      digest = fnv1a_u64(digest, reg.id.to_uint64())
      digest = fnv1a_u64(digest, reg.area.to_uint64())
      digest = fnv1a_u64(digest, reg.sum_r.reinterpret_as_uint64())
    }
  }
  digest
}

pub fn benchmark() -> UInt64 {
  let d1 = run_segmentation(128, 128, 0x2026_1218_1122_3344UL, 240L, 48_000L, 18)
  let d2 = run_segmentation(128, 128, 0x9988_7766_5544_3322UL, 420L, 85_000L, 10)
  fnv1a_u64(d1, d2)
}

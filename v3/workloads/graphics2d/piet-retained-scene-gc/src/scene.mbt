priv enum SceneNode {
  Group(Int, Affine2D, Array[SceneNode])
  ClipLayer(Int, Rect, Array[SceneNode])
  BlendLayer(Int, BlendMode, Double, Array[SceneNode])
  Leaf(Int, VectorShape, Color)
}

priv struct LayerFrame {
  mode : BlendMode
  opacity : Double
}

priv struct DrawItem {
  id : Int
  transform : Affine2D
  clip : Rect
  layers : Array[LayerFrame]
  shape : VectorShape
  color : Color
  world_bounds : Rect
  digest : UInt64
}

fn shape_digest(s : VectorShape) -> UInt64 {
  let mut h = 14695981039346656037UL
  match s {
    FillRect(r) => {
      h = hash_u64(h, 1UL)
      h = hash_u64(h, quant_f64(r.x0))
      h = hash_u64(h, quant_f64(r.y0))
      h = hash_u64(h, quant_f64(r.x1))
      h = hash_u64(h, quant_f64(r.y1))
    }
    RoundedRect(r, rad) => {
      h = hash_u64(h, 2UL)
      h = hash_u64(h, quant_f64(r.x0))
      h = hash_u64(h, quant_f64(r.y0))
      h = hash_u64(h, quant_f64(r.x1))
      h = hash_u64(h, quant_f64(r.y1))
      h = hash_u64(h, quant_f64(rad))
    }
    QuadRibbon(x0, y0, cx, cy, x1, y1, sw) => {
      h = hash_u64(h, 3UL)
      for v in [x0, y0, cx, cy, x1, y1, sw] {
        h = hash_u64(h, quant_f64(v))
      }
    }
    Disc(cx, cy, r) => {
      h = hash_u64(h, 4UL)
      h = hash_u64(h, quant_f64(cx))
      h = hash_u64(h, quant_f64(cy))
      h = hash_u64(h, quant_f64(r))
    }
  }
  h
}

fn compute_draw_digest(
  xform : Affine2D,
  clip : Rect,
  layers : Array[LayerFrame],
  shape : VectorShape,
  color : Color,
) -> UInt64 {
  let mut h = shape_digest(shape)
  for v in [xform.m00, xform.m01, xform.m10, xform.m11, xform.tx, xform.ty] {
    h = hash_u64(h, quant_f64(v))
  }
  for v in [clip.x0, clip.y0, clip.x1, clip.y1] {
    h = hash_u64(h, quant_f64(v))
  }
  for l in layers {
    let m : UInt64 = match l.mode {
      SrcOver => 1UL
      Multiply => 2UL
      Screen => 3UL
      Overlay => 4UL
    }
    h = hash_u64(h, m)
    h = hash_u64(h, quant_f64(l.opacity))
  }
  h = hash_u64(h, color.r.to_uint64())
  h = hash_u64(h, color.g.to_uint64())
  h = hash_u64(h, color.b.to_uint64())
  h = hash_u64(h, color.a.to_uint64())
  h
}

fn flatten_rec(
  node : SceneNode,
  cur_xform : Affine2D,
  cur_clip : Rect,
  cur_layers : Array[LayerFrame],
  out : Array[DrawItem],
) -> Unit {
  if cur_clip.is_empty() {
    return
  }
  match node {
    Group(gid, xform, children) => {
      let _ = gid
      let next_x = cur_xform.mul(xform)
      for ch in children {
        flatten_rec(ch, next_x, cur_clip, cur_layers, out)
      }
    }
    ClipLayer(cid, local_clip, children) => {
      let _ = cid
      let world_clip = cur_xform.transform_rect(local_clip).intersect(cur_clip)
      if !world_clip.is_empty() {
        for ch in children {
          flatten_rec(ch, cur_xform, world_clip, cur_layers, out)
        }
      }
    }
    BlendLayer(bid, mode, opacity, children) => {
      let _ = bid
      let next_layers = cur_layers.copy()
      next_layers.push({ mode, opacity })
      for ch in children {
        flatten_rec(ch, cur_xform, cur_clip, next_layers, out)
      }
    }
    Leaf(id, shape, color) => {
      let raw_bounds = cur_xform.transform_rect(shape.local_bounds())
      let world_bounds = raw_bounds.intersect(cur_clip)
      if !world_bounds.is_empty() {
        let digest = compute_draw_digest(cur_xform, cur_clip, cur_layers, shape, color)
        out.push({
          id,
          transform: cur_xform,
          clip: cur_clip,
          layers: cur_layers.copy(),
          shape,
          color,
          world_bounds,
          digest,
        })
      }
    }
  }
}

priv struct CompiledFrame {
  items : Array[DrawItem]
  rtree : RTree
}

fn compile_scene(root : SceneNode, canvas : Rect) -> CompiledFrame {
  let items : Array[DrawItem] = []
  flatten_rec(root, Affine2D::identity(), canvas, [], items)
  let leaves : Array[RTreeLeaf] = []
  for it in items {
    leaves.push({ id: it.id, bounds: it.world_bounds, digest: it.digest })
  }
  let rtree = RTree::build(leaves)
  { items, rtree }
}

/// Diff previous and current R-trees to produce minimal coalesced dirty rectangles.
fn diff_frames(prev : CompiledFrame, next : CompiledFrame, canvas : Rect) -> Array[Rect] {
  let raw_dirty : Array[Rect] = []
  // Check removed or mutated items from prev
  for it in prev.items {
    match next.rtree.by_id.get(it.id) {
      None => raw_dirty.push(it.world_bounds)
      Some(new_leaf) => {
        if new_leaf.digest != it.digest {
          raw_dirty.push(it.world_bounds)
          raw_dirty.push(new_leaf.bounds)
        }
      }
    }
  }
  // Check newly added items in next
  for it in next.items {
    if prev.rtree.by_id.get(it.id) is None {
      raw_dirty.push(it.world_bounds)
    }
  }
  coalesce_dirty_rects(raw_dirty, canvas)
}

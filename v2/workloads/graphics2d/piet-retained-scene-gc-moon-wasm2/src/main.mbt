fn build_frame_scene(frame_idx : Int) -> SceneNode {
  let t = frame_idx.to_double()
  let mut next_id = 1
  let alloc_id = fn() -> Int {
    let id = next_id
    next_id = next_id + 1
    id
  }

  // Background panel & header bar (static across frames -> zero dirty rects!)
  let static_panel = Group(
    alloc_id(),
    Affine2D::identity(),
    [
      Leaf(alloc_id(), RoundedRect({ x0: 12.0, y0: 12.0, x1: 244.0, y1: 244.0 }, 10.0), { r: 232, g: 236, b: 244, a: 255 }),
      Leaf(alloc_id(), FillRect({ x0: 12.0, y0: 12.0, x1: 244.0, y1: 42.0 }), { r: 44, g: 62, b: 88, a: 255 }),
      Leaf(alloc_id(), Disc(28.0, 27.0, 6.0), { r: 235, g: 92, b: 88, a: 255 }),
      Leaf(alloc_id(), Disc(46.0, 27.0, 6.0), { r: 240, g: 185, b: 68, a: 255 }),
      Leaf(alloc_id(), Disc(64.0, 27.0, 6.0), { r: 84, g: 196, b: 112, a: 255 }),
    ],
  )

  // Left card grid (static except item 2 when frame_idx >= 4)
  let card_children : Array[SceneNode] = []
  for row = 0; row < 3; row = row + 1 {
    for col = 0; col < 2; col = col + 1 {
      let x = 24.0 + col.to_double() * 50.0
      let y = 56.0 + row.to_double() * 56.0
      let id = alloc_id()
      let shift = if frame_idx >= 4 && row == 1 && col == 1 {
        (t - 4.0) * 3.0
      } else {
        0.0
      }
      let col_rgb = if row == 2 && frame_idx % 3 == 0 {
        { r: 78, g: 148, b: 220, a: 240 }
      } else {
        { r: 255, g: 255, b: 255, a: 245 }
      }
      card_children.push(
        Leaf(id, RoundedRect({ x0: x + shift, y0: y, x1: x + 42.0 + shift, y1: y + 44.0 }, 6.0), col_rgb),
      )
    }
  }
  let left_cards = ClipLayer(
    alloc_id(),
    { x0: 20.0, y0: 52.0, x1: 124.0, y1: 228.0 },
    card_children,
  )

  // Right animated viewport with clip + blend layer + rotating/oscillating ribbon & discs
  let anim_offset_x = 180.0 + 18.0 * @math.sin(t * 0.45)
  let anim_offset_y = 132.0 + 14.0 * @math.cos(t * 0.35)
  let ribbon_node = BlendLayer(
    alloc_id(),
    Multiply,
    0.85,
    [
      Group(
        alloc_id(),
        Affine2D::translate(anim_offset_x, anim_offset_y).mul(Affine2D::rotate(t * 0.18)),
        [
          Leaf(alloc_id(), QuadRibbon(-34.0, -18.0, 4.0, 28.0, 36.0, -12.0, 6.0), { r: 224, g: 82, b: 120, a: 220 }),
          Leaf(alloc_id(), Disc(0.0, 0.0, 14.0), { r: 66, g: 165, b: 245, a: 210 }),
        ],
      ),
    ],
  )

  let overlay_nodes : Array[SceneNode] = [ribbon_node]
  if frame_idx >= 3 && frame_idx <= 7 {
    let mode = if frame_idx % 2 == 0 { Screen } else { Overlay }
    overlay_nodes.push(
      BlendLayer(
        alloc_id(),
        mode,
        0.75,
        [
          Leaf(alloc_id(), RoundedRect({ x0: 142.0, y0: 170.0, x1: 226.0, y1: 218.0 }, 8.0), { r: 250, g: 196, b: 64, a: 210 }),
        ],
      ),
    )
  }

  let right_viewport = ClipLayer(
    alloc_id(),
    { x0: 132.0, y0: 54.0, x1: 236.0, y1: 228.0 },
    overlay_nodes,
  )

  Group(alloc_id(), Affine2D::identity(), [static_panel, left_cards, right_viewport])
}

fn fnv_bytes(h_in : UInt64, bytes : Array[Byte]) -> UInt64 {
  let mut h = h_in
  for b in bytes {
    h = (h ^ b.to_uint64()) * 1099511628211UL
  }
  h
}

pub fn benchmark() -> UInt64 {
  let canvas : Rect = { x0: 0.0, y0: 0.0, x1: canvas_w.to_double(), y1: canvas_h.to_double() }
  let fb_inc : Array[Byte] = Array::make(canvas_w * canvas_h * 4, b'\x00')
  let fb_ref : Array[Byte] = Array::make(canvas_w * canvas_h * 4, b'\x00')

  // Frame 0: full render
  let mut prev_frame = compile_scene(build_frame_scene(0), canvas)
  let _ = rasterize_region(fb_inc, prev_frame, canvas)

  let mut h = 14695981039346656037UL
  let mut total_dirty_area = 0.0
  let mut total_pixels_touched = 0
  let damage_log = @buffer.Buffer()

  for f = 1; f <= 8; f = f + 1 {
    let next_frame = compile_scene(build_frame_scene(f), canvas)
    let dirty_rects = diff_frames(prev_frame, next_frame, canvas)
    for dr in dirty_rects {
      total_dirty_area = total_dirty_area + dr.area()
      total_pixels_touched = total_pixels_touched + rasterize_region(fb_inc, next_frame, dr)
      damage_log.write_int_le(dr.x0.to_int())
      damage_log.write_int_le(dr.y0.to_int())
      damage_log.write_int_le(dr.x1.to_int())
      damage_log.write_int_le(dr.y1.to_int())
    }

    // On frames 2 and 5, verify bit-exact equivalence between incremental dirty-rect update and full re-render!
    if f == 2 || f == 5 {
      let _ = rasterize_region(fb_ref, next_frame, canvas)
      for i = 0; i < fb_inc.length(); i = i + 1 {
        if fb_inc[i] != fb_ref[i] {
          return 0UL
        }
      }
    }

    h = hash_u64(h, dirty_rects.length().to_uint64())
    prev_frame = next_frame
  }

  // Dirty-rect invalidation must touch far less area than 8 full 256x256 frames (8 * 65536 = 524288)
  if total_dirty_area <= 0.0 || total_dirty_area >= 400000.0 {
    return 0UL
  }

  h = fnv_bytes(h, fb_inc)
  h = fnv_bytes(h, damage_log.to_bytes().to_array())
  h = hash_u64(h, total_pixels_touched.to_uint64())
  h = hash_u64(h, quant_f64(total_dirty_area))
  h
}

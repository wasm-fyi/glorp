let canvas_w : Int = 256
let canvas_h : Int = 256

fn clamp_u8(v : Int) -> Byte {
  if v < 0 {
    b'\x00'
  } else if v > 255 {
    b'\xff'
  } else {
    v.to_byte()
  }
}

fn blend_channel(dst : Int, src : Int, mode : BlendMode) -> Int {
  match mode {
    SrcOver => src
    Multiply => (dst * src + 127) / 255
    Screen => dst + src - (dst * src + 127) / 255
    Overlay => {
      if dst < 128 {
        (2 * dst * src + 127) / 255
      } else {
        255 - (2 * (255 - dst) * (255 - src) + 127) / 255
      }
    }
  }
}

fn eval_shape_coverage(shape : VectorShape, lx : Double, ly : Double) -> Double {
  match shape {
    FillRect(r) => {
      if lx >= r.x0 && lx <= r.x1 && ly >= r.y0 && ly <= r.y1 {
        1.0
      } else {
        0.0
      }
    }
    RoundedRect(r, rad) => {
      let cx = 0.5 * (r.x0 + r.x1)
      let cy = 0.5 * (r.y0 + r.y1)
      let hx = 0.5 * (r.x1 - r.x0) - rad
      let hy = 0.5 * (r.y1 - r.y0) - rad
      let dx = (lx - cx).abs() - hx
      let dy = (ly - cy).abs() - hy
      let ox = if dx > 0.0 { dx } else { 0.0 }
      let oy = if dy > 0.0 { dy } else { 0.0 }
      let inside = if dx > dy { dx } else { dy }
      let d = (ox * ox + oy * oy).sqrt() + (if inside < 0.0 { inside } else { 0.0 }) - rad
      let cov = 0.5 - d
      if cov < 0.0 {
        0.0
      } else if cov > 1.0 {
        1.0
      } else {
        cov
      }
    }
    Disc(cx, cy, rad) => {
      let dx = lx - cx
      let dy = ly - cy
      let d = (dx * dx + dy * dy).sqrt() - rad
      let cov = 0.5 - d
      if cov < 0.0 {
        0.0
      } else if cov > 1.0 {
        1.0
      } else {
        cov
      }
    }
    QuadRibbon(x0, y0, cx, cy, x1, y1, sw) => {
      // Sample quadratic Bezier with 6 segments for distance-to-ribbon
      let mut min_d2 = 1.0e12
      let mut px = x0
      let mut py = y0
      let steps = 6
      for i = 1; i <= steps; i = i + 1 {
        let t = i.to_double() / steps.to_double()
        let omt = 1.0 - t
        let nx = omt * omt * x0 + 2.0 * omt * t * cx + t * t * x1
        let ny = omt * omt * y0 + 2.0 * omt * t * cy + t * t * y1
        let sx = nx - px
        let sy = ny - py
        let sl2 = sx * sx + sy * sy
        let u = if sl2 > 1.0e-9 {
          let raw = ((lx - px) * sx + (ly - py) * sy) / sl2
          if raw < 0.0 { 0.0 } else if raw > 1.0 { 1.0 } else { raw }
        } else {
          0.0
        }
        let dx = lx - (px + u * sx)
        let dy = ly - (py + u * sy)
        let d2 = dx * dx + dy * dy
        if d2 < min_d2 {
          min_d2 = d2
        }
        px = nx
        py = ny
      }
      let d = min_d2.sqrt() - sw * 0.5
      let cov = 0.5 - d
      if cov < 0.0 {
        0.0
      } else if cov > 1.0 {
        1.0
      } else {
        cov
      }
    }
  }
}

fn invert_affine(a : Affine2D) -> Affine2D {
  let det = a.m00 * a.m11 - a.m01 * a.m10
  if det.abs() < 1.0e-12 {
    return Affine2D::identity()
  }
  let inv = 1.0 / det
  let m00 = a.m11 * inv
  let m01 = -a.m01 * inv
  let m10 = -a.m10 * inv
  let m11 = a.m00 * inv
  {
    m00,
    m01,
    m10,
    m11,
    tx: -(m00 * a.tx + m01 * a.ty),
    ty: -(m10 * a.tx + m11 * a.ty),
  }
}

fn rasterize_region(fb : Array[Byte], frame : CompiledFrame, region : Rect) -> Int {
  let rx0 = (region.x0.floor().to_int()).clamp(min=0, max=canvas_w)
  let ry0 = (region.y0.floor().to_int()).clamp(min=0, max=canvas_h)
  let rx1 = (region.x1.ceil().to_int()).clamp(min=0, max=canvas_w)
  let ry1 = (region.y1.ceil().to_int()).clamp(min=0, max=canvas_h)
  if rx1 <= rx0 || ry1 <= ry0 {
    return 0
  }

  // Clear dirty region to light slate background (#f4f6f9)
  for y = ry0; y < ry1; y = y + 1 {
    for x = rx0; x < rx1; x = x + 1 {
      let off = (y * canvas_w + x) * 4
      fb[off] = b'\xf4'
      fb[off + 1] = b'\xf6'
      fb[off + 2] = b'\xf9'
      fb[off + 3] = b'\xff'
    }
  }

  // Query R-tree for only items intersecting this dirty rect, then composite in scene z-order
  let hits = frame.rtree.query(region)
  let hit_ids : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap([])
  for h in hits {
    hit_ids.set(h.id, true)
  }

  let mut pixels_touched = 0
  for item in frame.items {
    if hit_ids.get(item.id) is None {
      continue
    }
    let eff = item.world_bounds.intersect(region)
    if eff.is_empty() {
      continue
    }
    let ix0 = eff.x0.floor().to_int().clamp(min=rx0, max=rx1)
    let iy0 = eff.y0.floor().to_int().clamp(min=ry0, max=ry1)
    let ix1 = eff.x1.ceil().to_int().clamp(min=rx0, max=rx1)
    let iy1 = eff.y1.ceil().to_int().clamp(min=ry0, max=ry1)
    if ix1 <= ix0 || iy1 <= iy0 {
      continue
    }

    let inv = invert_affine(item.transform)
    let mut layer_opacity = 1.0
    let mut blend_mode = SrcOver
    for l in item.layers {
      layer_opacity = layer_opacity * l.opacity
      blend_mode = l.mode
    }
    let base_alpha = (item.color.a.to_double() / 255.0) * layer_opacity

    for y = iy0; y < iy1; y = y + 1 {
      let py = y.to_double() + 0.5
      for x = ix0; x < ix1; x = x + 1 {
        let px = x.to_double() + 0.5
        if px < item.clip.x0 || px > item.clip.x1 || py < item.clip.y0 || py > item.clip.y1 {
          continue
        }
        let (lx, ly) = inv.apply(px, py)
        let cov = eval_shape_coverage(item.shape, lx, ly)
        if cov <= 0.002 {
          continue
        }
        let alpha = cov * base_alpha
        let off = (y * canvas_w + x) * 4
        let dr = fb[off].to_int()
        let dg = fb[off + 1].to_int()
        let db = fb[off + 2].to_int()

        let br = blend_channel(dr, item.color.r, blend_mode)
        let bg = blend_channel(dg, item.color.g, blend_mode)
        let bb = blend_channel(db, item.color.b, blend_mode)

        let inv_a = 1.0 - alpha
        fb[off] = clamp_u8((dr.to_double() * inv_a + br.to_double() * alpha + 0.5).to_int())
        fb[off + 1] = clamp_u8((dg.to_double() * inv_a + bg.to_double() * alpha + 0.5).to_int())
        fb[off + 2] = clamp_u8((db.to_double() * inv_a + bb.to_double() * alpha + 0.5).to_int())
        fb[off + 3] = b'\xff'
        pixels_touched = pixels_touched + 1
      }
    }
  }
  pixels_touched
}

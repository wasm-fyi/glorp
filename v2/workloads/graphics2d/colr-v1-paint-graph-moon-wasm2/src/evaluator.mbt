// ============================================================================
// Recursive OpenType COLRv1 Paint DAG Evaluator (WasmGC + Exceptions)
// ============================================================================

priv struct EvalStats {
  mut nodes_visited : Int
  mut glyphs_rasterized : Int
  mut composite_ops : Int
  mut cycles_caught : Int
}

priv struct EvalCtx {
  font : ColrFont
  palette_idx : Int
  visited : @hashmap.HashMap[Int, Bool]
  stats : EvalStats
}

fn make_mask_coverage(
  outline : GlyphOutline,
  inv_xf : Affine2x3,
  width : Int,
  height : Int,
  scale_to_em : Double,
) -> Array[Double] {
  let cov = Array::make(width * height, 0.0)
  for py = 0; py < height; py = py + 1 {
    let fy = (py.to_double() + 0.5) * scale_to_em
    let row = py * width
    for px = 0; px < width; px = px + 1 {
      let fx = (px.to_double() + 0.5) * scale_to_em
      cov[row + px] = glyph_coverage_2x2(outline, inv_xf, fx, fy, scale_to_em)
    }
  }
  cov
}

fn fill_solid_masked(
  dst : Canvas,
  color : Rgba,
  mask : Array[Double]?,
  clip : ClipBox?,
  scale_to_em : Double,
) -> Unit {
  let w = dst.width
  let h = dst.height
  for py = 0; py < h; py = py + 1 {
    let fy = (py.to_double() + 0.5) * scale_to_em
    let row = py * w
    for px = 0; px < w; px = px + 1 {
      let fx = (px.to_double() + 0.5) * scale_to_em
      let in_clip = match clip {
        Some(cb) => fx >= cb.xmin && fx <= cb.xmax && fy >= cb.ymin && fy <= cb.ymax
        None => true
      }
      if in_clip {
        let cov = match mask {
          Some(m) => m[row + px]
          None => 1.0
        }
        if cov > 0.0 {
          let s = {
            r: color.r * cov,
            g: color.g * cov,
            b: color.b * cov,
            a: color.a * cov,
          }
          dst.pixels[row + px] = composite_pixel(
            s,
            dst.pixels[row + px],
            SrcOver,
          )
        }
      }
    }
  }
}

fn eval_paint(
  ctx : EvalCtx,
  paint_idx : Int,
  xf : Affine2x3,
  dst : Canvas,
  mask : Array[Double]?,
  clip : ClipBox?,
  scale_to_em : Double,
  depth : Int,
) -> Unit raise PaintEvalError {
  if depth > 24 {
    raise DepthExceeded(depth)
  }
  if paint_idx < 0 || paint_idx >= ctx.font.paints.length() {
    raise InvalidPaintNode(paint_idx)
  }
  match ctx.visited.get(paint_idx) {
    Some(true) => raise CycleDetected(paint_idx)
    _ => ()
  }
  ctx.visited.set(paint_idx, true)
  ctx.stats.nodes_visited = ctx.stats.nodes_visited + 1

  let node = ctx.font.paints[paint_idx]
  match node {
    PaintColrLayers(children) => {
      for i = 0; i < children.length(); i = i + 1 {
        eval_paint(
          ctx,
          children[i],
          xf,
          dst,
          mask,
          clip,
          scale_to_em,
          depth + 1,
        )
      }
    }
    PaintSolid(color_idx, alpha) => {
      let c = resolve_palette_color(ctx.font, ctx.palette_idx, color_idx, alpha)
      fill_solid_masked(dst, c, mask, clip, scale_to_em)
    }
    PaintLinearGradient(x0, y0, x1, y1, x2, y2, stops, mode) => {
      match xf.invert() {
        Some(inv) => {
          let w = dst.width
          let h = dst.height
          for py = 0; py < h; py = py + 1 {
            let fy = (py.to_double() + 0.5) * scale_to_em
            let row = py * w
            for px = 0; px < w; px = px + 1 {
              let fx = (px.to_double() + 0.5) * scale_to_em
              let cov = match mask {
                Some(m) => m[row + px]
                None => 1.0
              }
              if cov > 0.0 {
                let (gx, gy) = inv.apply(fx, fy)
                let c = eval_linear_gradient(
                  ctx.font,
                  ctx.palette_idx,
                  x0,
                  y0,
                  x1,
                  y1,
                  x2,
                  y2,
                  stops,
                  mode,
                  gx,
                  gy,
                )
                let s = {
                  r: c.r * cov,
                  g: c.g * cov,
                  b: c.b * cov,
                  a: c.a * cov,
                }
                dst.pixels[row + px] = composite_pixel(
                  s,
                  dst.pixels[row + px],
                  SrcOver,
                )
              }
            }
          }
        }
        None => ()
      }
    }
    PaintRadialGradient(x0, y0, r0, x1, y1, r1, stops, mode) => {
      match xf.invert() {
        Some(inv) => {
          let w = dst.width
          let h = dst.height
          for py = 0; py < h; py = py + 1 {
            let fy = (py.to_double() + 0.5) * scale_to_em
            let row = py * w
            for px = 0; px < w; px = px + 1 {
              let fx = (px.to_double() + 0.5) * scale_to_em
              let cov = match mask {
                Some(m) => m[row + px]
                None => 1.0
              }
              if cov > 0.0 {
                let (gx, gy) = inv.apply(fx, fy)
                let c = eval_radial_gradient(
                  ctx.font,
                  ctx.palette_idx,
                  x0,
                  y0,
                  r0,
                  x1,
                  y1,
                  r1,
                  stops,
                  mode,
                  gx,
                  gy,
                )
                let s = {
                  r: c.r * cov,
                  g: c.g * cov,
                  b: c.b * cov,
                  a: c.a * cov,
                }
                dst.pixels[row + px] = composite_pixel(
                  s,
                  dst.pixels[row + px],
                  SrcOver,
                )
              }
            }
          }
        }
        None => ()
      }
    }
    PaintSweepGradient(cx, cy, start_deg, end_deg, stops, mode) => {
      match xf.invert() {
        Some(inv) => {
          let w = dst.width
          let h = dst.height
          for py = 0; py < h; py = py + 1 {
            let fy = (py.to_double() + 0.5) * scale_to_em
            let row = py * w
            for px = 0; px < w; px = px + 1 {
              let fx = (px.to_double() + 0.5) * scale_to_em
              let cov = match mask {
                Some(m) => m[row + px]
                None => 1.0
              }
              if cov > 0.0 {
                let (gx, gy) = inv.apply(fx, fy)
                let c = eval_sweep_gradient(
                  ctx.font,
                  ctx.palette_idx,
                  cx,
                  cy,
                  start_deg,
                  end_deg,
                  stops,
                  mode,
                  gx,
                  gy,
                )
                let s = {
                  r: c.r * cov,
                  g: c.g * cov,
                  b: c.b * cov,
                  a: c.a * cov,
                }
                dst.pixels[row + px] = composite_pixel(
                  s,
                  dst.pixels[row + px],
                  SrcOver,
                )
              }
            }
          }
        }
        None => ()
      }
    }
    PaintGlyph(glyph_id, child_idx) => {
      if glyph_id < 0 || glyph_id >= ctx.font.glyphs.length() {
        raise InvalidGlyph(glyph_id)
      }
      ctx.stats.glyphs_rasterized = ctx.stats.glyphs_rasterized + 1
      match xf.invert() {
        Some(inv) => {
          let glyph_cov = make_mask_coverage(
            ctx.font.glyphs[glyph_id],
            inv,
            dst.width,
            dst.height,
            scale_to_em,
          )
          let combined_mask = match mask {
            Some(outer) => {
              let merged = Array::make(glyph_cov.length(), 0.0)
              for i = 0; i < glyph_cov.length(); i = i + 1 {
                merged[i] = glyph_cov[i] * outer[i]
              }
              Some(merged)
            }
            None => Some(glyph_cov)
          }
          eval_paint(
            ctx,
            child_idx,
            xf,
            dst,
            combined_mask,
            clip,
            scale_to_em,
            depth + 1,
          )
        }
        None => ()
      }
    }
    PaintColrGlyph(base_gid) => {
      match ctx.font.base_glyphs.get(base_gid) {
        Some(root_idx) =>
          eval_paint(
            ctx,
            root_idx,
            xf,
            dst,
            mask,
            clip,
            scale_to_em,
            depth + 1,
          )
        None => raise InvalidGlyph(base_gid)
      }
    }
    PaintTransform(m, child_idx) =>
      eval_paint(
        ctx,
        child_idx,
        xf.mul(m),
        dst,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
    PaintTranslate(tx, ty, child_idx) =>
      eval_paint(
        ctx,
        child_idx,
        xf.mul(Affine2x3::translate(tx, ty)),
        dst,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
    PaintScale(sx, sy, cx, cy, child_idx) =>
      eval_paint(
        ctx,
        child_idx,
        xf.mul(Affine2x3::scale_around(sx, sy, cx, cy)),
        dst,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
    PaintRotate(angle_deg, cx, cy, child_idx) => {
      let rad = angle_deg * (@math.PI / 180.0)
      eval_paint(
        ctx,
        child_idx,
        xf.mul(Affine2x3::rotate_around(rad, cx, cy)),
        dst,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
    }
    PaintSkew(kx_deg, ky_deg, cx, cy, child_idx) => {
      let kx = kx_deg * (@math.PI / 180.0)
      let ky = ky_deg * (@math.PI / 180.0)
      eval_paint(
        ctx,
        child_idx,
        xf.mul(Affine2x3::skew_around(kx, ky, cx, cy)),
        dst,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
    }
    PaintComposite(src_idx, mode, dst_idx) => {
      ctx.stats.composite_ops = ctx.stats.composite_ops + 1
      let src_buf = Canvas::new(dst.width, dst.height)
      let dst_buf = Canvas::new(dst.width, dst.height)
      eval_paint(
        ctx,
        dst_idx,
        xf,
        dst_buf,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
      eval_paint(
        ctx,
        src_idx,
        xf,
        src_buf,
        mask,
        clip,
        scale_to_em,
        depth + 1,
      )
      for i = 0; i < dst.pixels.length(); i = i + 1 {
        let comp = composite_pixel(src_buf.pixels[i], dst_buf.pixels[i], mode)
        dst.pixels[i] = composite_pixel(comp, dst.pixels[i], SrcOver)
      }
    }
  }
  ctx.visited.set(paint_idx, false)
}

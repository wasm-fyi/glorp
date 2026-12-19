// ============================================================================
// OpenType COLRv1 Gradient & Color-Line Evaluation (Linear, Radial, Sweep)
// ============================================================================

fn resolve_palette_color(
  font : ColrFont,
  palette_idx : Int,
  color_idx : Int,
  alpha_mul : Double,
) -> Rgba {
  let base = if color_idx == 0xFFFF {
    font.foreground
  } else if palette_idx >= 0 && palette_idx < font.palettes.length() {
    let pal = font.palettes[palette_idx]
    if color_idx >= 0 && color_idx < pal.length() {
      pal[color_idx]
    } else {
      Rgba::zero()
    }
  } else {
    Rgba::zero()
  }
  let a = clamp01(alpha_mul)
  { r: base.r * a, g: base.g * a, b: base.b * a, a: base.a * a }
}

fn apply_extend(t : Double, mode : ExtendMode) -> Double {
  match mode {
    Pad => clamp01(t)
    Repeat => t - @math.floor(t)
    Reflect => {
      let f = t - @math.floor(t * 0.5) * 2.0
      if f > 1.0 {
        2.0 - f
      } else {
        f
      }
    }
  }
}

fn sample_color_line(
  font : ColrFont,
  palette_idx : Int,
  stops : Array[ColorStop],
  t_raw : Double,
  mode : ExtendMode,
) -> Rgba {
  let n = stops.length()
  if n == 0 {
    return Rgba::zero()
  }
  if n == 1 {
    return resolve_palette_color(
      font,
      palette_idx,
      stops[0].palette_index,
      stops[0].alpha,
    )
  }
  let t = apply_extend(t_raw, mode)
  if t <= stops[0].offset {
    return resolve_palette_color(
      font,
      palette_idx,
      stops[0].palette_index,
      stops[0].alpha,
    )
  }
  let last = n - 1
  if t >= stops[last].offset {
    return resolve_palette_color(
      font,
      palette_idx,
      stops[last].palette_index,
      stops[last].alpha,
    )
  }
  let mut idx = 0
  while idx < last && stops[idx + 1].offset < t {
    idx = idx + 1
  }
  let s0 = stops[idx]
  let s1 = stops[idx + 1]
  let span = s1.offset - s0.offset
  let frac = if span <= 1.0e-9 { 0.0 } else { (t - s0.offset) / span }
  let c0 = resolve_palette_color(font, palette_idx, s0.palette_index, s0.alpha)
  let c1 = resolve_palette_color(font, palette_idx, s1.palette_index, s1.alpha)
  let inv = 1.0 - frac
  {
    r: c0.r * inv + c1.r * frac,
    g: c0.g * inv + c1.g * frac,
    b: c0.b * inv + c1.b * frac,
    a: c0.a * inv + c1.a * frac,
  }
}

fn eval_linear_gradient(
  font : ColrFont,
  palette_idx : Int,
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  stops : Array[ColorStop],
  mode : ExtendMode,
  px : Double,
  py : Double,
) -> Rgba {
  // COLRv1 spec: project p0->p1 perpendicular to p0->p2
  let vx = x2 - x0
  let vy = y2 - y0
  // Rotate v by -90 deg (or +90 deg) to get gradient axis perpendicular to p0->p2
  let nx = vy
  let ny = -vx
  let dx = x1 - x0
  let dy = y1 - y0
  let denom = dx * nx + dy * ny
  let t = if denom.abs() < 1.0e-12 {
    let len2 = dx * dx + dy * dy
    if len2 < 1.0e-12 {
      0.0
    } else {
      ((px - x0) * dx + (py - y0) * dy) / len2
    }
  } else {
    ((px - x0) * nx + (py - y0) * ny) / denom
  }
  sample_color_line(font, palette_idx, stops, t, mode)
}

fn eval_radial_gradient(
  font : ColrFont,
  palette_idx : Int,
  x0 : Double,
  y0 : Double,
  r0 : Double,
  x1 : Double,
  y1 : Double,
  r1 : Double,
  stops : Array[ColorStop],
  mode : ExtendMode,
  px : Double,
  py : Double,
) -> Rgba {
  // Two-circle radial gradient solver: ||(p - c0) - t * dc||^2 = (r0 + t * dr)^2
  let cdx = x1 - x0
  let cdy = y1 - y0
  let dr = r1 - r0
  let pdx = px - x0
  let pdy = py - y0
  let a = cdx * cdx + cdy * cdy - dr * dr
  let b = -2.0 * (pdx * cdx + pdy * cdy + r0 * dr)
  let c = pdx * pdx + pdy * pdy - r0 * r0
  if a.abs() < 1.0e-10 {
    if b.abs() < 1.0e-10 {
      return Rgba::zero()
    }
    let t = -c / b
    if r0 + t * dr < 0.0 {
      return Rgba::zero()
    }
    return sample_color_line(font, palette_idx, stops, t, mode)
  }
  let disc = b * b - 4.0 * a * c
  if disc < 0.0 {
    return Rgba::zero()
  }
  let sq = disc.sqrt()
  let inv2a = 0.5 / a
  let t1 = (-b + sq) * inv2a
  let t2 = (-b - sq) * inv2a
  let t_max = if t1 > t2 { t1 } else { t2 }
  let t_min = if t1 < t2 { t1 } else { t2 }
  let chosen = if r0 + t_max * dr >= 0.0 {
    t_max
  } else if r0 + t_min * dr >= 0.0 {
    t_min
  } else {
    return Rgba::zero()
  }
  sample_color_line(font, palette_idx, stops, chosen, mode)
}

fn eval_sweep_gradient(
  font : ColrFont,
  palette_idx : Int,
  cx : Double,
  cy : Double,
  start_deg : Double,
  end_deg : Double,
  stops : Array[ColorStop],
  mode : ExtendMode,
  px : Double,
  py : Double,
) -> Rgba {
  let span = end_deg - start_deg
  if span.abs() < 1.0e-9 {
    return Rgba::zero()
  }
  let ang_rad = @math.atan2(py - cy, px - cx)
  let mut ang_deg = ang_rad * (180.0 / @math.PI)
  if ang_deg < 0.0 {
    ang_deg = ang_deg + 360.0
  }
  let t = (ang_deg - start_deg) / span
  sample_color_line(font, palette_idx, stops, t, mode)
}

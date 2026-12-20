// ============================================================================
// Porter-Duff + CSS / COLRv1 Separable & Non-Separable HSL Blend Modes
// ============================================================================

fn min3(a : Double, b : Double, c : Double) -> Double {
  let m = if a < b { a } else { b }
  if m < c { m } else { c }
}

fn max3(a : Double, b : Double, c : Double) -> Double {
  let m = if a > b { a } else { b }
  if m > c { m } else { c }
}

fn hsl_lum(r : Double, g : Double, b : Double) -> Double {
  0.3 * r + 0.59 * g + 0.11 * b
}

fn hsl_sat(r : Double, g : Double, b : Double) -> Double {
  max3(r, g, b) - min3(r, g, b)
}

fn clip_color(r0 : Double, g0 : Double, b0 : Double) -> (Double, Double, Double) {
  let l = hsl_lum(r0, g0, b0)
  let n = min3(r0, g0, b0)
  let x = max3(r0, g0, b0)
  let mut r = r0
  let mut g = g0
  let mut b = b0
  if n < 0.0 {
    let denom = l - n
    if denom.abs() > 1.0e-12 {
      r = l + ((r - l) * l) / denom
      g = l + ((g - l) * l) / denom
      b = l + ((b - l) * l) / denom
    }
  }
  if x > 1.0 {
    let denom = x - l
    if denom.abs() > 1.0e-12 {
      r = l + ((r - l) * (1.0 - l)) / denom
      g = l + ((g - l) * (1.0 - l)) / denom
      b = l + ((b - l) * (1.0 - l)) / denom
    }
  }
  (clamp01(r), clamp01(g), clamp01(b))
}

fn set_lum(
  r : Double,
  g : Double,
  b : Double,
  l : Double,
) -> (Double, Double, Double) {
  let d = l - hsl_lum(r, g, b)
  clip_color(r + d, g + d, b + d)
}

fn set_sat(
  r : Double,
  g : Double,
  b : Double,
  s : Double,
) -> (Double, Double, Double) {
  // Sort channels cleanly using 3-element network
  let mn = min3(r, g, b)
  let mx = max3(r, g, b)
  let span = mx - mn
  if span <= 1.0e-12 {
    return (0.0, 0.0, 0.0)
  }
  let nr = ((r - mn) * s) / span
  let ng = ((g - mn) * s) / span
  let nb = ((b - mn) * s) / span
  (nr, ng, nb)
}

fn blend_channel(mode : CompositeMode, cb : Double, cs : Double) -> Double {
  match mode {
    Multiply => cb * cs
    Screen => cb + cs - cb * cs
    Overlay =>
      if cb <= 0.5 {
        2.0 * cb * cs
      } else {
        1.0 - 2.0 * (1.0 - cb) * (1.0 - cs)
      }
    Darken => if cb < cs { cb } else { cs }
    Lighten => if cb > cs { cb } else { cs }
    ColorDodge =>
      if cb <= 0.0 {
        0.0
      } else if cs >= 1.0 {
        1.0
      } else {
        let v = cb / (1.0 - cs)
        if v > 1.0 { 1.0 } else { v }
      }
    ColorBurn =>
      if cb >= 1.0 {
        1.0
      } else if cs <= 0.0 {
        0.0
      } else {
        let v = 1.0 - (1.0 - cb) / cs
        if v < 0.0 { 0.0 } else { v }
      }
    HardLight =>
      if cs <= 0.5 {
        2.0 * cb * cs
      } else {
        1.0 - 2.0 * (1.0 - cb) * (1.0 - cs)
      }
    SoftLight =>
      if cs <= 0.5 {
        cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb)
      } else {
        let d = if cb <= 0.25 {
          ((16.0 * cb - 12.0) * cb + 4.0) * cb
        } else {
          cb.sqrt()
        }
        cb + (2.0 * cs - 1.0) * (d - cb)
      }
    Difference => (cb - cs).abs()
    Exclusion => cb + cs - 2.0 * cb * cs
    _ => cs
  }
}

fn composite_pixel(src : Rgba, dst : Rgba, mode : CompositeMode) -> Rgba {
  match mode {
    Clear => Rgba::zero()
    Src => src
    Dest => dst
    SrcOver => {
      let inv = 1.0 - src.a
      {
        r: src.r + dst.r * inv,
        g: src.g + dst.g * inv,
        b: src.b + dst.b * inv,
        a: src.a + dst.a * inv,
      }
    }
    DestOver => {
      let inv = 1.0 - dst.a
      {
        r: dst.r + src.r * inv,
        g: dst.g + src.g * inv,
        b: dst.b + src.b * inv,
        a: dst.a + src.a * inv,
      }
    }
    SrcIn => {
      {
        r: src.r * dst.a,
        g: src.g * dst.a,
        b: src.b * dst.a,
        a: src.a * dst.a,
      }
    }
    DestIn => {
      {
        r: dst.r * src.a,
        g: dst.g * src.a,
        b: dst.b * src.a,
        a: dst.a * src.a,
      }
    }
    SrcOut => {
      let inv = 1.0 - dst.a
      { r: src.r * inv, g: src.g * inv, b: src.b * inv, a: src.a * inv }
    }
    DestOut => {
      let inv = 1.0 - src.a
      { r: dst.r * inv, g: dst.g * inv, b: dst.b * inv, a: dst.a * inv }
    }
    SrcAtop => {
      let inv_s = 1.0 - src.a
      {
        r: src.r * dst.a + dst.r * inv_s,
        g: src.g * dst.a + dst.g * inv_s,
        b: src.b * dst.a + dst.b * inv_s,
        a: dst.a,
      }
    }
    DestAtop => {
      let inv_d = 1.0 - dst.a
      {
        r: dst.r * src.a + src.r * inv_d,
        g: dst.g * src.a + src.g * inv_d,
        b: dst.b * src.a + src.b * inv_d,
        a: src.a,
      }
    }
    Xor => {
      let inv_s = 1.0 - src.a
      let inv_d = 1.0 - dst.a
      {
        r: src.r * inv_d + dst.r * inv_s,
        g: src.g * inv_d + dst.g * inv_s,
        b: src.b * inv_d + dst.b * inv_s,
        a: src.a * inv_d + dst.a * inv_s,
      }
    }
    Plus => {
      {
        r: clamp01(src.r + dst.r),
        g: clamp01(src.g + dst.g),
        b: clamp01(src.b + dst.b),
        a: clamp01(src.a + dst.a),
      }
    }
    _ => {
      // Separable & HSL blend modes using premultiplied SrcOver-style composition
      let sa = src.a
      let da = dst.a
      if sa <= 1.0e-9 && da <= 1.0e-9 {
        return Rgba::zero()
      }
      let sr = if sa > 1.0e-9 { clamp01(src.r / sa) } else { 0.0 }
      let sg = if sa > 1.0e-9 { clamp01(src.g / sa) } else { 0.0 }
      let sb = if sa > 1.0e-9 { clamp01(src.b / sa) } else { 0.0 }
      let dr = if da > 1.0e-9 { clamp01(dst.r / da) } else { 0.0 }
      let dg = if da > 1.0e-9 { clamp01(dst.g / da) } else { 0.0 }
      let db = if da > 1.0e-9 { clamp01(dst.b / da) } else { 0.0 }
      let (br, bg, bb) = match mode {
        HslHue => {
          let (tr, tg, tb) = set_sat(sr, sg, sb, hsl_sat(dr, dg, db))
          set_lum(tr, tg, tb, hsl_lum(dr, dg, db))
        }
        HslSaturation => {
          let (tr, tg, tb) = set_sat(dr, dg, db, hsl_sat(sr, sg, sb))
          set_lum(tr, tg, tb, hsl_lum(dr, dg, db))
        }
        HslColor => set_lum(sr, sg, sb, hsl_lum(dr, dg, db))
        HslLuminosity => set_lum(dr, dg, db, hsl_lum(sr, sg, sb))
        _ =>
          (
            blend_channel(mode, dr, sr),
            blend_channel(mode, dg, sg),
            blend_channel(mode, db, sb),
          )
      }
      let inv_d = 1.0 - da
      let inv_s = 1.0 - sa
      let sda = sa * da
      {
        r: clamp01(src.r * inv_d + dst.r * inv_s + sda * br),
        g: clamp01(src.g * inv_d + dst.g * inv_s + sda * bg),
        b: clamp01(src.b * inv_d + dst.b * inv_s + sda * bb),
        a: clamp01(sa + da - sda),
      }
    }
  }
}

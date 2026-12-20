// ============================================================================
// Deterministic OpenType COLRv1 Color Font Corpus Builder
// ============================================================================

fn make_glyph(cmds : Array[PathCmd]) -> GlyphOutline {
  { edges: flatten_outline(cmds) }
}

fn rect_cmds(x : Double, y : Double, w : Double, h : Double) -> Array[PathCmd] {
  [
    MoveTo(x, y),
    LineTo(x + w, y),
    LineTo(x + w, y + h),
    LineTo(x, y + h),
    Close,
  ]
}

fn rounded_diamond_cmds(cx : Double, cy : Double, r : Double) -> Array[PathCmd] {
  [
    MoveTo(cx, cy - r),
    QuadTo(cx + r * 0.85, cy - r * 0.85, cx + r, cy),
    QuadTo(cx + r * 0.85, cy + r * 0.85, cx, cy + r),
    QuadTo(cx - r * 0.85, cy + r * 0.85, cx - r, cy),
    QuadTo(cx - r * 0.85, cy - r * 0.85, cx, cy - r),
    Close,
  ]
}

fn star_cmds(
  cx : Double,
  cy : Double,
  r_outer : Double,
  r_inner : Double,
  pts : Int,
) -> Array[PathCmd] {
  let cmds : Array[PathCmd] = []
  let total = pts * 2
  for i = 0; i < total; i = i + 1 {
    let ang = (i.to_double() * @math.PI) / pts.to_double() - @math.PI * 0.5
    let r = if i % 2 == 0 { r_outer } else { r_inner }
    let x = cx + r * @math.cos(ang)
    let y = cy + r * @math.sin(ang)
    if i == 0 {
      cmds.push(MoveTo(x, y))
    } else {
      cmds.push(LineTo(x, y))
    }
  }
  cmds.push(Close)
  cmds
}

fn ring_cmds(cx : Double, cy : Double, r_out : Double, r_in : Double) -> Array[PathCmd] {
  let k = 0.5522847498
  let ko = r_out * k
  let ki = r_in * k
  [
    // Outer circle CW
    MoveTo(cx + r_out, cy),
    CubicTo(cx + r_out, cy + ko, cx + ko, cy + r_out, cx, cy + r_out),
    CubicTo(cx - ko, cy + r_out, cx - r_out, cy + ko, cx - r_out, cy),
    CubicTo(cx - r_out, cy - ko, cx - ko, cy - r_out, cx, cy - r_out),
    CubicTo(cx + ko, cy - r_out, cx + r_out, cy - ko, cx + r_out, cy),
    Close,
    // Inner circle CCW (hole)
    MoveTo(cx + r_in, cy),
    CubicTo(cx + r_in, cy - ki, cx + ki, cy - r_in, cx, cy - r_in),
    CubicTo(cx - ki, cy - r_in, cx - r_in, cy - ki, cx - r_in, cy),
    CubicTo(cx - r_in, cy + ki, cx - ki, cy + r_in, cx, cy + r_in),
    CubicTo(cx + ki, cy + r_in, cx + r_in, cy + ki, cx + r_in, cy),
    Close,
  ]
}

fn shield_cmds(cx : Double, cy : Double, w : Double, h : Double) -> Array[PathCmd] {
  [
    MoveTo(cx - w, cy - h * 0.8),
    LineTo(cx + w, cy - h * 0.8),
    CubicTo(cx + w, cy + h * 0.2, cx + w * 0.5, cy + h * 0.7, cx, cy + h),
    CubicTo(cx - w * 0.5, cy + h * 0.7, cx - w, cy + h * 0.2, cx - w, cy - h * 0.8),
    Close,
  ]
}

fn build_colr_font() -> ColrFont {
  let pal0 : Array[Rgba] = [
    Rgba::from_bytes(245, 72, 66, 255),   // 0 coral red
    Rgba::from_bytes(255, 198, 54, 255),  // 1 gold
    Rgba::from_bytes(44, 168, 255, 255),  // 2 sky blue
    Rgba::from_bytes(30, 52, 94, 255),    // 3 deep navy
    Rgba::from_bytes(82, 214, 129, 255),  // 4 mint green
    Rgba::from_bytes(255, 255, 255, 235), // 5 highlight white
    Rgba::from_bytes(168, 85, 247, 255),  // 6 violet
    Rgba::from_bytes(251, 146, 60, 255),  // 7 amber
  ]
  let pal1 : Array[Rgba] = [
    Rgba::from_bytes(16, 185, 129, 255),
    Rgba::from_bytes(244, 114, 182, 255),
    Rgba::from_bytes(59, 130, 246, 255),
    Rgba::from_bytes(17, 24, 39, 255),
    Rgba::from_bytes(250, 204, 21, 255),
    Rgba::from_bytes(243, 244, 246, 235),
    Rgba::from_bytes(236, 72, 153, 255),
    Rgba::from_bytes(14, 165, 233, 255),
  ]

  let glyphs : Array[GlyphOutline] = [
    make_glyph(ring_cmds(500.0, 500.0, 420.0, 210.0)),           // 0: thick ring
    make_glyph(star_cmds(500.0, 500.0, 380.0, 165.0, 5)),        // 1: 5-pt star
    make_glyph(shield_cmds(500.0, 500.0, 360.0, 410.0)),         // 2: heraldic shield
    make_glyph(rounded_diamond_cmds(500.0, 500.0, 360.0)),       // 3: rounded diamond
    make_glyph(rect_cmds(180.0, 180.0, 640.0, 640.0)),           // 4: square plate
    make_glyph(star_cmds(500.0, 500.0, 340.0, 230.0, 8)),        // 5: 8-pt gear/badge
    make_glyph(ring_cmds(500.0, 500.0, 340.0, 0.0)),             // 6: solid disc
    make_glyph(rect_cmds(260.0, 120.0, 480.0, 760.0)),           // 7: vertical banner
  ]

  let grad_stops_warm : Array[ColorStop] = [
    { offset: 0.0, palette_index: 1, alpha: 1.0 },
    { offset: 0.5, palette_index: 7, alpha: 0.95 },
    { offset: 1.0, palette_index: 0, alpha: 1.0 },
  ]
  let grad_stops_cool : Array[ColorStop] = [
    { offset: 0.0, palette_index: 5, alpha: 0.9 },
    { offset: 0.45, palette_index: 2, alpha: 1.0 },
    { offset: 1.0, palette_index: 3, alpha: 1.0 },
  ]
  let grad_stops_sweep : Array[ColorStop] = [
    { offset: 0.0, palette_index: 0, alpha: 1.0 },
    { offset: 0.33, palette_index: 1, alpha: 1.0 },
    { offset: 0.66, palette_index: 4, alpha: 1.0 },
    { offset: 1.0, palette_index: 6, alpha: 1.0 },
  ]

  let paints : Array[Paint] = []
  fn add_paint(p : Paint) -> Int {
    let id = paints.length()
    paints.push(p)
    id
  }

  // Shared leaf paints (DAG subnodes)
  let solid_navy = add_paint(PaintSolid(3, 0.92))            // 0
  let solid_fg = add_paint(PaintSolid(0xFFFF, 0.85))         // 1
  let lin_warm = add_paint(
    PaintLinearGradient(150.0, 150.0, 850.0, 850.0, 150.0, 850.0, grad_stops_warm, Pad),
  )                                                          // 2
  let rad_cool = add_paint(
    PaintRadialGradient(420.0, 380.0, 30.0, 500.0, 500.0, 440.0, grad_stops_cool, Reflect),
  )                                                          // 3
  let sweep_prism = add_paint(
    PaintSweepGradient(500.0, 500.0, 0.0, 360.0, grad_stops_sweep, Repeat),
  )                                                          // 4

  // Shared glyph paints
  let g_disc_cool = add_paint(PaintGlyph(6, rad_cool))       // 5
  let g_star_warm = add_paint(PaintGlyph(1, lin_warm))       // 6
  let g_ring_sweep = add_paint(PaintGlyph(0, sweep_prism))   // 7
  let g_shield_navy = add_paint(PaintGlyph(2, solid_navy))   // 8

  // Base Glyph 100: Nested transform + radial disc + rotated star
  let rot_star = add_paint(PaintRotate(18.0, 500.0, 500.0, g_star_warm))
  let scaled_star = add_paint(PaintScale(0.72, 0.72, 500.0, 500.0, rot_star))
  let root_100 = add_paint(PaintColrLayers([g_disc_cool, scaled_star, g_ring_sweep]))

  // Base Glyph 101: Composite Multiply & Overlay badge
  let g_diamond_fg = add_paint(PaintGlyph(3, solid_fg))
  let skew_diamond = add_paint(PaintSkew(12.0, -6.0, 500.0, 500.0, g_diamond_fg))
  let comp_mul = add_paint(PaintComposite(skew_diamond, Multiply, g_disc_cool))
  let comp_hsl = add_paint(PaintComposite(g_star_warm, HslColor, comp_mul))
  let root_101 = add_paint(PaintColrLayers([g_shield_navy, comp_hsl]))

  // Base Glyph 102: PaintColrGlyph reuse + affine transform + Xor cutout
  let ref_100 = add_paint(PaintColrGlyph(100))
  let xf_100 = add_paint(
    PaintTransform(
      { xx: 0.65, yx: 0.12, xy: -0.12, yy: 0.65, dx: 180.0, dy: 160.0 },
      ref_100,
    ),
  )
  let gear_prism = add_paint(PaintGlyph(5, sweep_prism))
  let root_102 = add_paint(PaintComposite(xf_100, Screen, gear_prism))

  // Base Glyph 103: SoftLight + ColorDodge layered emblem
  let g_banner_warm = add_paint(PaintGlyph(7, lin_warm))
  let tr_banner = add_paint(PaintTranslate(35.0, -25.0, g_banner_warm))
  let comp_dodge = add_paint(PaintComposite(tr_banner, ColorDodge, g_ring_sweep))
  let comp_soft = add_paint(PaintComposite(g_star_warm, SoftLight, comp_dodge))
  let root_103 = add_paint(PaintColrLayers([g_shield_navy, comp_soft]))

  // Base Glyph 104: SrcIn mask composition + Difference
  let g_plate_sweep = add_paint(PaintGlyph(4, sweep_prism))
  let mask_in = add_paint(PaintComposite(g_plate_sweep, SrcIn, g_diamond_fg))
  let root_104 = add_paint(PaintComposite(g_star_warm, Difference, mask_in))

  // Base Glyph 105: Exercise remaining Porter-Duff + HSL + Blend composite modes
  let g_ring_warm = add_paint(PaintGlyph(0, lin_warm))
  let g_disc_fg = add_paint(PaintGlyph(6, solid_fg))
  let c1 = add_paint(PaintComposite(g_star_warm, Overlay, g_disc_cool))
  let c2 = add_paint(PaintComposite(g_ring_warm, Xor, c1))
  let c3 = add_paint(PaintComposite(g_diamond_fg, HardLight, c2))
  let c4 = add_paint(PaintComposite(g_plate_sweep, ColorBurn, c3))
  let c5 = add_paint(PaintComposite(g_banner_warm, Exclusion, c4))
  let c6 = add_paint(PaintComposite(g_disc_fg, Darken, c5))
  let c7 = add_paint(PaintComposite(g_star_warm, Lighten, c6))
  let c8 = add_paint(PaintComposite(g_ring_sweep, Plus, c7))
  let c9 = add_paint(PaintComposite(g_diamond_fg, HslHue, c8))
  let c10 = add_paint(PaintComposite(g_ring_warm, HslSaturation, c9))
  let c11 = add_paint(PaintComposite(g_plate_sweep, HslLuminosity, c10))
  let c12 = add_paint(PaintComposite(g_disc_cool, SrcAtop, c11))
  let c13 = add_paint(PaintComposite(g_star_warm, DestAtop, c12))
  let c14 = add_paint(PaintComposite(g_ring_sweep, DestOver, c13))
  let c15 = add_paint(PaintComposite(g_banner_warm, DestIn, c14))
  let c16 = add_paint(PaintComposite(g_diamond_fg, SrcOut, c15))
  let c17 = add_paint(PaintComposite(g_ring_warm, DestOut, c16))
  let c18 = add_paint(PaintComposite(g_disc_fg, Src, c17))
  let c19 = add_paint(PaintComposite(g_star_warm, Dest, c18))
  let root_105 = add_paint(PaintComposite(g_disc_fg, Clear, c19))
  let root_106 = add_paint(PaintColrLayers([c11, root_105, c19]))

  // Base Glyph 107: Intentional cyclic DAG node to verify WasmGC exception cycle guard
  let cycle_a_idx = paints.length()
  let _ = add_paint(PaintSolid(0, 1.0)) // placeholder
  let cycle_b_idx = add_paint(PaintRotate(30.0, 500.0, 500.0, cycle_a_idx))
  paints[cycle_a_idx] = PaintTranslate(10.0, 10.0, cycle_b_idx)

  let base_glyphs : @hashmap.HashMap[Int, Int] = @hashmap.from_array([
    (100, root_100),
    (101, root_101),
    (102, root_102),
    (103, root_103),
    (104, root_104),
    (106, root_106),
    (107, cycle_a_idx),
  ])

  let clip_boxes : @hashmap.HashMap[Int, ClipBox] = @hashmap.from_array([
    (100, { xmin: 60.0, ymin: 60.0, xmax: 940.0, ymax: 940.0 }),
    (101, { xmin: 100.0, ymin: 60.0, xmax: 900.0, ymax: 940.0 }),
    (102, { xmin: 80.0, ymin: 80.0, xmax: 920.0, ymax: 920.0 }),
    (103, { xmin: 80.0, ymin: 80.0, xmax: 920.0, ymax: 920.0 }),
    (104, { xmin: 120.0, ymin: 120.0, xmax: 880.0, ymax: 880.0 }),
    (106, { xmin: 40.0, ymin: 40.0, xmax: 960.0, ymax: 960.0 }),
  ])

  {
    palettes: [pal0, pal1],
    foreground: Rgba::from_bytes(25, 32, 48, 255),
    glyphs,
    paints,
    base_glyphs,
    clip_boxes,
  }
}

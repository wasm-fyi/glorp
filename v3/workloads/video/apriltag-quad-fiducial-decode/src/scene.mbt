// Synthetic Multi-Tag Perspective-Skewed Grayscale Video Frame Generator

pub struct TagPlacement {
  tag_idx : Int
  cx : Double
  cy : Double
  scale : Double
  angle_rad : Double
  persp_x : Double
  persp_y : Double
}

fn eval_tag_intensity(code : UInt64, tx : Double, ty : Double) -> Double {
  // Tag spans [-1, 1] for 8x8 black-bordered fiducial; [-1.25, 1.25] is white quiet zone
  if tx < -1.0 || tx > 1.0 || ty < -1.0 || ty > 1.0 {
    return 236.0
  }
  let gx = ((tx + 1.0) * 4.0).floor().to_int()
  let gy = ((ty + 1.0) * 4.0).floor().to_int()
  let cx = if gx < 0 { 0 } else if gx > 7 { 7 } else { gx }
  let cy = if gy < 0 { 0 } else if gy > 7 { 7 } else { gy }
  if cx == 0 || cx == 7 || cy == 0 || cy == 7 {
    return 20.0 // 1-cell black border
  }
  let bit_idx = (cy - 1) * 6 + (cx - 1)
  if ((code >> bit_idx) & 1UL) == 1UL { 236.0 } else { 20.0 }
}

fn render_placed_tag(frame : GrayFrame, dict : Array[TagCode], pl : TagPlacement) -> Unit {
  let code = dict[pl.tag_idx].rot_codes[0]
  let ca = @math.cos(pl.angle_rad)
  let sa = @math.sin(pl.angle_rad)

  // Map pixel (x, y) back to tag space (tx, ty) via inverse similarity + perspective warp
  let span = (pl.scale * 1.65).ceil().to_int()
  let x0 = if pl.cx.to_int() - span < 0 { 0 } else { pl.cx.to_int() - span }
  let x1 = if pl.cx.to_int() + span >= frame.w { frame.w - 1 } else { pl.cx.to_int() + span }
  let y0 = if pl.cy.to_int() - span < 0 { 0 } else { pl.cy.to_int() - span }
  let y1 = if pl.cy.to_int() + span >= frame.h { frame.h - 1 } else { pl.cy.to_int() + span }

  for y = y0; y <= y1; y = y + 1 {
    for x = x0; x <= x1; x = x + 1 {
      let mut sum = 0.0
      // 2x2 sub-pixel anti-aliasing
      for sy = 0; sy < 2; sy = sy + 1 {
        for sx = 0; sx < 2; sx = sx + 1 {
          let px = x.to_double() + (sx.to_double() + 0.5) * 0.5 - pl.cx
          let py = y.to_double() + (sy.to_double() + 0.5) * 0.5 - pl.cy
          let rx = (ca * px + sa * py) / pl.scale
          let ry = (-sa * px + ca * py) / pl.scale
          let w = 1.0 + pl.persp_x * rx + pl.persp_y * ry
          let tx = rx / w
          let ty = ry / w
          if tx >= -1.25 && tx <= 1.25 && ty >= -1.25 && ty <= 1.25 {
            sum = sum + eval_tag_intensity(code, tx, ty)
          } else {
            sum = sum + frame.px[y * frame.w + x].to_double()
          }
        }
      }
      frame.px[y * frame.w + x] = (sum * 0.25).round().to_int()
    }
  }
}

pub fn build_test_frames(dict : Array[TagCode]) -> Array[GrayFrame] {
  let frames : Array[GrayFrame] = []
  let w = 144
  let h = 144

  let scenes : Array[Array[TagPlacement]] = [
    [
      { tag_idx: 0, cx: 42.3, cy: 43.7, scale: 22.0, angle_rad: 0.28, persp_x: 0.10, persp_y: -0.06 },
      { tag_idx: 3, cx: 102.6, cy: 44.1, scale: 20.5, angle_rad: -0.45, persp_x: -0.08, persp_y: 0.09 },
      { tag_idx: 7, cx: 74.2, cy: 103.5, scale: 23.5, angle_rad: 1.15, persp_x: 0.07, persp_y: 0.11 },
    ],
    [
      { tag_idx: 2, cx: 45.0, cy: 46.0, scale: 21.0, angle_rad: 2.05, persp_x: -0.09, persp_y: -0.07 },
      { tag_idx: 5, cx: 103.0, cy: 99.0, scale: 22.5, angle_rad: -1.30, persp_x: 0.11, persp_y: 0.05 },
    ],
    [
      { tag_idx: 11, cx: 72.4, cy: 71.8, scale: 32.0, angle_rad: 0.62, persp_x: 0.13, persp_y: -0.09 },
    ],
  ]

  let mut rng = 0x9e3779b97f4a7c15UL
  for s = 0; s < scenes.length(); s = s + 1 {
    let f = GrayFrame::new(w, h, 118)
    // Add smooth textured background gradient
    for y = 0; y < h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        let base = 104 + ((x * 28) / w) + ((y * 18) / h)
        f.px[y * w + x] = base
      }
    }
    for p = 0; p < scenes[s].length(); p = p + 1 {
      render_placed_tag(f, dict, scenes[s][p])
    }
    // Apply deterministic sensor read noise (+-3 gray levels)
    for idx = 0; idx < w * h; idx = idx + 1 {
      rng = rng * 6364136223846793005UL + 1442695040888963407UL
      let n = ((rng >> 40) & 7UL).to_int() - 3
      let v = f.px[idx] + n
      f.px[idx] = if v < 0 { 0 } else if v > 255 { 255 } else { v }
    }
    frames.push(f)
  }
  frames
}

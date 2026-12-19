const IMG_W : Int = 96
const IMG_H : Int = 96

priv struct GrayImg {
  w : Int
  h : Int
  px : FixedArray[Double]
}

fn GrayImg::new(w : Int, h : Int) -> GrayImg {
  { w, h, px: FixedArray::make(w * h, 0.0) }
}

fn GrayImg::at(self : GrayImg, x : Int, y : Int) -> Double {
  let cx = if x < 0 { 0 } else if x >= self.w { self.w - 1 } else { x }
  let cy = if y < 0 { 0 } else if y >= self.h { self.h - 1 } else { y }
  self.px[cy * self.w + cx]
}

/// Synthesizes a 96x96 smooth-antialiased geometric scene with exact sub-pixel circles,
/// rotated rectangle, and inner annulus for Devernay edge extraction.
fn synthesize_edge_scene() -> GrayImg {
  let img = GrayImg::new(IMG_W, IMG_H)
  let cx = 48.0
  let cy = 48.0
  let cos_a = 0.86602540378 // cos(30 deg)
  let sin_a = 0.5           // sin(30 deg)

  for y = 0; y < IMG_H; y = y + 1 {
    for x = 0; x < IMG_W; x = x + 1 {
      let fx = x.to_double() + 0.35
      let fy = y.to_double() - 0.25
      let dx = fx - cx
      let dy = fy - cy
      let r = (dx * dx + dy * dy).sqrt()

      let mut val = 24.0
      // Outer smooth ring (radius 34.4)
      let outer_s = 1.0 / (1.0 + m_exp((r - 34.4) * 1.4))
      val = val + 110.0 * outer_s

      // Inner dark disk (radius 14.7)
      let inner_s = 1.0 / (1.0 + m_exp((r - 14.7) * 1.5))
      val = val - 75.0 * inner_s

      // Rotated rectangle at upper-left (center 25, 25)
      let rx = fx - 25.3
      let ry = fy - 24.8
      let ux = rx * cos_a + ry * sin_a
      let uy = -rx * sin_a + ry * cos_a
      let box_d = m_max(m_abs(ux) - 10.6, m_abs(uy) - 6.4)
      let box_s = 1.0 / (1.0 + m_exp(box_d * 1.6))
      val = val + 80.0 * box_s

      // Off-center ellipse at (71.2, 70.6)
      let ex = (fx - 71.2) / 11.5
      let ey = (fy - 70.6) / 7.2
      let er = (ex * ex + ey * ey).sqrt()
      let ell_s = 1.0 / (1.0 + m_exp((er - 1.0) * 8.0))
      val = val + 95.0 * ell_s

      img.px[y * IMG_W + x] = m_clamp(val, 0.0, 255.0)
    }
  }
  img
}

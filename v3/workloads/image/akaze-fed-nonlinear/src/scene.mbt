const IMG_W : Int = 72
const IMG_H : Int = 72

priv struct GrayImage {
  w : Int
  h : Int
  data : FixedArray[Double]
}

fn GrayImage::new(w : Int, h : Int) -> GrayImage {
  { w, h, data: FixedArray::make(w * h, 0.0) }
}

fn GrayImage::at(self : GrayImage, x : Int, y : Int) -> Double {
  let cx = if x < 0 { 0 } else if x >= self.w { self.w - 1 } else { x }
  let cy = if y < 0 { 0 } else if y >= self.h { self.h - 1 } else { y }
  self.data[cy * self.w + cx]
}

fn GrayImage::bilinear(self : GrayImage, fx : Double, fy : Double) -> Double {
  let x0 = m_floor_i(fx)
  let y0 = m_floor_i(fy)
  let tx = fx - x0.to_double()
  let ty = fy - y0.to_double()
  let v00 = self.at(x0, y0)
  let v10 = self.at(x0 + 1, y0)
  let v01 = self.at(x0, y0 + 1)
  let v11 = self.at(x0 + 1, y0 + 1)
  let top = v00 * (1.0 - tx) + v10 * tx
  let bot = v01 * (1.0 - tx) + v11 * tx
  top * (1.0 - ty) + bot * ty
}

fn synthesize_akaze_scene(shift_x : Double, shift_y : Double, rot_rad : Double) -> GrayImage {
  let img = GrayImage::new(IMG_W, IMG_H)
  let cx = IMG_W.to_double() * 0.5
  let cy = IMG_H.to_double() * 0.5
  let cr = m_cos(rot_rad)
  let sr = m_sin(rot_rad)

  for y = 0; y < IMG_H; y = y + 1 {
    for x = 0; x < IMG_W; x = x + 1 {
      let dx = x.to_double() - cx - shift_x
      let dy = y.to_double() - cy - shift_y
      let u = dx * cr + dy * sr + cx
      let v = -dx * sr + dy * cr + cy

      // Multi-scale blobs + checkerboard corners + rotated ellipses + ridge texture
      let mut val = 0.18 + 0.08 * m_sin(u * 0.11) * m_cos(v * 0.09)

      // Checkerboard region in upper-left quadrant
      if u >= 8.0 && u < 34.0 && v >= 8.0 && v < 34.0 {
        let bx = m_sin((u - 8.0) * 0.55)
        let by = m_sin((v - 8.0) * 0.55)
        val = val + 0.32 * bx * by
      }

      // Gaussian multi-scale feature blobs
      let centers : Array[(Double, Double, Double, Double)] = [
        (20.0, 50.0, 3.2, 0.65),
        (52.0, 20.0, 4.0, 0.70),
        (50.0, 50.0, 2.5, -0.55),
        (36.0, 36.0, 5.2, 0.60),
        (58.0, 38.0, 2.2, 0.50),
        (16.0, 20.0, 2.8, -0.45),
        (32.0, 56.0, 3.6, 0.55),
        (46.0, 12.0, 2.0, 0.45),
      ]
      for i = 0; i < centers.length(); i = i + 1 {
        let (bx, by, sig, amp) = centers[i]
        let rx = u - bx
        let ry = v - by
        let r2 = (rx * rx + ry * ry) / (2.0 * sig * sig)
        val = val + amp * m_exp(-r2)
      }

      // Sharp polygonal step edge for nonlinear edge-preserving diffusion test
      if u * 0.6 + v * 0.8 > 58.0 && u * 0.6 + v * 0.8 < 74.0 && u > 34.0 {
        val = val + 0.28
      }

      img.data[y * IMG_W + x] = m_clamp(val, 0.0, 1.0)
    }
  }
  img
}

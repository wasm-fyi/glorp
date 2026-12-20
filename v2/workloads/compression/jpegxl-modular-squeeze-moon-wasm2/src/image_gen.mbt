// Synthetic multi-channel test image generator (gradients, edges, circles, textured UI tiles)

pub struct Image {
  w : Int
  h : Int
  channels : Array[Array[Int]] // 3 planes [R, G, B], each w * h
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn clamp_u8(v : Int) -> Int {
  if v < 0 { 0 } else if v > 255 { 255 } else { v }
}

pub fn generate_test_image(w : Int, h : Int, mode : Int, seed : UInt64) -> Image {
  let rng : Ref[UInt64] = { val: seed }
  let n = w * h
  let r_plane = Array::make(n, 0)
  let g_plane = Array::make(n, 0)
  let b_plane = Array::make(n, 0)

  let cx = w / 2
  let cy = h / 2
  let rad2 = (w * w) / 9

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let idx = y * w + x
      let dx = x - cx
      let dy = y - cy
      let d2 = dx * dx + dy * dy
      let noise = (splitmix64(rng) & 7UL).to_int() - 3

      let (r, g, b) = if mode == 0 {
        // Smooth sky gradient + crisp geometric overlay + subtle noise
        let base_r = (x * 200) / w + 25
        let base_g = (y * 180) / h + 40
        let base_b = ((x + y) * 120) / (w + h) + 60
        if d2 < rad2 {
          (220 + noise, 95 + noise, 70 + noise)
        } else if (x / 16 + y / 16) % 2 == 0 && x > w / 4 && x < (3 * w) / 4 && y > h / 4 {
          (base_r / 2 + 80, base_g / 2 + 90, base_b / 2 + 110)
        } else {
          (base_r + noise, base_g + noise, base_b + noise)
        }
      } else if mode == 1 {
        // Diagonal waves + sharp UI stripes
        let stripe = if (y / 8) % 3 == 0 { 40 } else { 0 }
        let wave = ((x * 5 + y * 3) % 64) * 3
        let r0 = 40 + wave + stripe + noise
        let g0 = 90 + (wave * 2) / 3 + (if d2 < rad2 * 2 { 55 } else { 0 })
        let b0 = 180 - wave / 2 + stripe
        (r0, g0, b0)
      } else {
        // High-frequency quantized tile texture + smooth ramp
        let cell = ((x >> 3) * 37 + (y >> 3) * 73) & 63
        let edge = if x % 16 == 0 || y % 16 == 0 { 48 } else { 0 }
        (cell * 3 + edge + noise, cell * 2 + 40 + noise, 210 - cell * 2 + edge)
      }

      r_plane[idx] = clamp_u8(r)
      g_plane[idx] = clamp_u8(g)
      b_plane[idx] = clamp_u8(b)
    }
  }
  { w, h, channels: [r_plane, g_plane, b_plane] }
}

pub fn Image::clone_planes(self : Image) -> Array[Array[Int]] {
  let out : Array[Array[Int]] = Array(capacity=self.channels.length())
  for c = 0; c < self.channels.length(); c = c + 1 {
    let src = self.channels[c]
    let dst = Array::make(src.length(), 0)
    for i = 0; i < src.length(); i = i + 1 {
      dst[i] = src[i]
    }
    out.push(dst)
  }
  out
}

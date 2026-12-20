// ============================================================================
// Procedural Multi-Region RGB Scene Generator & Separable Gaussian Pre-Filter
// ============================================================================

priv struct RgbImage {
  width : Int
  height : Int
  r : Array[Double]
  g : Array[Double]
  b : Array[Double]
}

fn clamp_int(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn clamp_byte(v : Double) -> Double {
  if v < 0.0 {
    0.0
  } else if v > 255.0 {
    255.0
  } else {
    v
  }
}

fn generate_scene(width : Int, height : Int, scene_id : Int) -> RgbImage {
  let n = width * height
  let r = Array::make(n, 0.0)
  let g = Array::make(n, 0.0)
  let b = Array::make(n, 0.0)

  let mut rng : UInt64 = 0xFE12_0001UL + scene_id.to_uint64() * 0x9E3779B97F4A7C15UL

  for y = 0; y < height; y = y + 1 {
    let fy = y.to_double() / height.to_double()
    for x = 0; x < width; x = x + 1 {
      let fx = x.to_double() / width.to_double()
      let idx = y * width + x

      let mut cr = 0.0
      let mut cg = 0.0
      let mut cb = 0.0

      if scene_id == 0 {
        // Textured landscape: sky gradient + sun + mountain ridge + buildings + water
        let hill_y = 0.48 + 0.09 * @math.sin(fx * 7.5) + 0.04 * @math.cos(fx * 15.0)
        if fy < hill_y {
          // Sky
          cr = 95.0 + 70.0 * fy
          cg = 145.0 + 55.0 * fy
          cb = 225.0 - 25.0 * fy
          let sdx = fx - 0.74
          let sdy = fy - 0.22
          if sdx * sdx + sdy * sdy < 0.0085 {
            cr = 250.0
            cg = 220.0
            cb = 110.0
          }
        } else if fy < 0.72 {
          // Mountain ridge with vertical foliage variation
          let shade = 0.85 + 0.15 * @math.sin(fx * 35.0 + fy * 20.0)
          cr = 58.0 * shade
          cg = 118.0 * shade
          cb = 64.0 * shade
        } else {
          // Foreground river with ripples
          let rip = 12.0 * @math.sin(fx * 42.0 + fy * 65.0)
          cr = 35.0 + rip * 0.5
          cg = 95.0 + rip
          cb = 165.0 + rip
        }
        // Geometric tower / building foreground silhouette
        if x >= 18 && x <= 34 && y >= 38 && y <= 76 {
          cr = 185.0
          cg = 125.0
          cb = 95.0
          if ((x - 20) % 5 < 3) && ((y - 42) % 7 < 4) && x > 20 && x < 32 {
            cr = 235.0
            cg = 235.0
            cb = 175.0
          }
        }
      } else {
        // Synthetic multi-texture benchmark: overlapping shapes + stripes + checkerboard
        cr = 42.0 + 30.0 * fx
        cg = 46.0 + 35.0 * fy
        cb = 58.0 + 25.0 * (1.0 - fx)

        // Diagonal striped disk
        let dx1 = fx - 0.34
        let dy1 = fy - 0.36
        if dx1 * dx1 + dy1 * dy1 < 0.052 {
          let stripe = 0.5 + 0.5 * @math.sin((fx + fy) * 55.0)
          cr = 195.0 + 40.0 * stripe
          cg = 75.0 + 35.0 * stripe
          cb = 65.0
        }

        // Smooth shaded polygon / diamond
        let manh = (fx - 0.68).abs() + (fy - 0.44).abs()
        if manh < 0.21 {
          cr = 60.0 + 40.0 * fx
          cg = 175.0 + 50.0 * (1.0 - manh * 3.0)
          cb = 195.0
        }

        // Fine checkerboard patch
        if x >= 44 && x <= 82 && y >= 58 && y <= 88 {
          let cell = ((x / 6) + (y / 6)) & 1
          if cell == 0 {
            cr = 225.0
            cg = 215.0
            cb = 195.0
          } else {
            cr = 55.0
            cg = 60.0
            cb = 85.0
          }
        }
      }

      // Deterministic subtle texture noise
      rng = rng * 6364136223846793005UL + 1442695040888963407UL
      let n_val = (((rng >> 48) & 0xFFUL).to_int() - 128).to_double() * 0.045
      r[idx] = clamp_byte(cr + n_val)
      g[idx] = clamp_byte(cg + n_val)
      b[idx] = clamp_byte(cb - n_val * 0.5)
    }
  }

  { width, height, r, g, b }
}

fn gaussian_smooth_plane(src : Array[Double], w : Int, h : Int) -> Array[Double] {
  // 5-tap Gaussian kernel for sigma ~ 0.85
  let k0 = 0.0751
  let k1 = 0.2418
  let k2 = 0.3662
  let tmp = Array::make(w * h, 0.0)
  let dst = Array::make(w * h, 0.0)

  for y = 0; y < h; y = y + 1 {
    let row = y * w
    for x = 0; x < w; x = x + 1 {
      let xm2 = src[row + clamp_int(x - 2, 0, w - 1)]
      let xm1 = src[row + clamp_int(x - 1, 0, w - 1)]
      let x0  = src[row + x]
      let xp1 = src[row + clamp_int(x + 1, 0, w - 1)]
      let xp2 = src[row + clamp_int(x + 2, 0, w - 1)]
      tmp[row + x] = k0 * (xm2 + xp2) + k1 * (xm1 + xp1) + k2 * x0
    }
  }

  for y = 0; y < h; y = y + 1 {
    let ym2 = clamp_int(y - 2, 0, h - 1) * w
    let ym1 = clamp_int(y - 1, 0, h - 1) * w
    let y0  = y * w
    let yp1 = clamp_int(y + 1, 0, h - 1) * w
    let yp2 = clamp_int(y + 2, 0, h - 1) * w
    for x = 0; x < w; x = x + 1 {
      dst[y0 + x] = k0 * (tmp[ym2 + x] + tmp[yp2 + x]) +
        k1 * (tmp[ym1 + x] + tmp[yp1 + x]) +
        k2 * tmp[y0 + x]
    }
  }

  dst
}

fn smooth_rgb(img : RgbImage) -> RgbImage {
  {
    width: img.width,
    height: img.height,
    r: gaussian_smooth_plane(img.r, img.width, img.height),
    g: gaussian_smooth_plane(img.g, img.width, img.height),
    b: gaussian_smooth_plane(img.b, img.width, img.height),
  }
}

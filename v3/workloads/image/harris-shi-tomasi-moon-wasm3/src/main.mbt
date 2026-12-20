fn fnv1a64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn synthesize_corner_scene(w : Int, h : Int, pass : Int) -> FixedArray[Double] {
  let img = FixedArray::make(w * h, 0.0)
  for y = 0; y < h; y = y + 1 {
    let fy = y.to_double()
    for x = 0; x < w; x = x + 1 {
      let fx = x.to_double()
      let mut val = 28.0 + 0.4 * fx + 0.3 * fy

      // Checkerboard region (dense saddle corners)
      if x >= 12 && x < 48 && y >= 12 && y < 48 {
        if ((((x - 12) / 9) ^ ((y - 12) / 9)) & 1) == 1 {
          val = 225.0
        } else {
          val = 32.0
        }
      }

      // Rotated diamond / square corners
      let cx = 68.0 + (pass * 3).to_double()
      let cy = 30.0
      let u = (fx - cx) * 0.866025 - (fy - cy) * 0.5
      let v = (fx - cx) * 0.5 + (fy - cy) * 0.866025
      if u.abs() < 13.0 && v.abs() < 13.0 {
        val = 235.0
        if u.abs() < 6.0 && v.abs() < 6.0 {
          val = 45.0
        }
      }

      // L-junction and T-junction test block (bottom-left)
      if (x >= 16 && x < 44 && y >= 62 && y < 70) ||
        (x >= 16 && x < 24 && y >= 62 && y < 86) ||
        (x >= 34 && x < 42 && y >= 54 && y < 70) {
        val = 210.0
      }

      // Disk + inscribed triangle (bottom-right)
      let dx = fx - 70.0
      let dy = fy - 70.0
      if dx * dx + dy * dy < 196.0 {
        val = 180.0
        if x >= 62 && x < 78 && y >= 62 && y < 78 {
          val = 40.0
        }
      }

      img[y * w + x] = val
    }
  }
  img
}

pub fn benchmark() -> UInt64 {
  let w = 96
  let h = 96
  let n = w * h
  let mut hash = 14695981039346656037UL

  for pass = 0; pass < 2; pass = pass + 1 {
    let img = synthesize_corner_scene(w, h, pass)
    let maps = compute_structure_tensor_maps(img, w, h, 0.04)

    let harris_corners = extract_corners_nms(maps.harris, w, h, 12000.0, 64)
    let st_corners = extract_corners_nms(maps.shi_tomasi, w, h, 18.0, 64)

    if harris_corners.length() < 16 || st_corners.length() < 16 {
      return 0xDEAD0001UL | pass.to_uint64()
    }

    let consensus = count_consensus_corners(harris_corners, st_corners)
    if consensus < 10 {
      return 0xDEAD0002UL | pass.to_uint64()
    }

    // Verify eigenvalue identity: lambda_min <= 0.5 * trace on all pixels
    for i = 0; i < n; i = i + 1 {
      if maps.shi_tomasi[i] > maps.traces[i] * 0.5 + 1.0e-6 {
        return 0xDEAD0003UL | pass.to_uint64()
      }
      if i % 16 == 0 {
        let qtr = (maps.traces[i] * 4.0).to_int().to_uint64()
        let qlm = (maps.shi_tomasi[i] * 8.0).to_int().to_uint64()
        hash = fnv1a64(hash, qtr ^ (qlm << 24))
      }
    }

    hash = fnv1a64(hash, harris_corners.length().to_uint64())
    hash = fnv1a64(hash, st_corners.length().to_uint64())
    hash = fnv1a64(hash, consensus.to_uint64())

    for i = 0; i < harris_corners.length(); i = i + 1 {
      let c = harris_corners[i]
      let sx = (c.sub_x * 64.0 + 0.5).to_int().to_uint64()
      let sy = (c.sub_y * 64.0 + 0.5).to_int().to_uint64()
      let sr = (c.response * 0.25).to_int().to_uint64()
      hash = fnv1a64(hash, sx | (sy << 16) | (sr << 32))
    }
    for i = 0; i < st_corners.length(); i = i + 1 {
      let c = st_corners[i]
      let sx = (c.sub_x * 64.0 + 0.5).to_int().to_uint64()
      let sy = (c.sub_y * 64.0 + 0.5).to_int().to_uint64()
      let sr = (c.response * 16.0).to_int().to_uint64()
      hash = fnv1a64(hash, sx | (sy << 16) | (sr << 32))
    }
  }

  hash
}

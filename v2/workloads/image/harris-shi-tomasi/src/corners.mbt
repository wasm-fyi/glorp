pub struct Corner {
  x : Int
  y : Int
  sub_x : Double
  sub_y : Double
  response : Double
}

/// 5x5 Non-Maximum Suppression + 2D quadratic Taylor sub-pixel refinement.
pub fn extract_corners_nms(
  resp : FixedArray[Double],
  w : Int,
  h : Int,
  min_response : Double,
  max_corners : Int
) -> Array[Corner] {
  let corners : Array[Corner] = []
  let margin = 4
  for y = margin; y < h - margin; y = y + 1 {
    let r0 = y * w
    for x = margin; x < w - margin; x = x + 1 {
      let center = resp[r0 + x]
      if center <= min_response {
        continue
      }

      let mut is_max = true
      for dy = -2; dy <= 2; dy = dy + 1 {
        let nb = (y + dy) * w
        for dx = -2; dx <= 2; dx = dx + 1 {
          if dx == 0 && dy == 0 {
            continue
          }
          let nv = resp[nb + x + dx]
          if nv > center || (nv == center && (dy < 0 || (dy == 0 && dx < 0))) {
            is_max = false
            break
          }
        }
        if !is_max {
          break
        }
      }

      if !is_max {
        continue
      }

      // 2D quadratic Taylor sub-pixel refinement using 3x3 neighborhood
      let rm = (y - 1) * w
      let rp = (y + 1) * w
      let gx = 0.5 * (resp[r0 + x + 1] - resp[r0 + x - 1])
      let gy = 0.5 * (resp[rp + x] - resp[rm + x])
      let hxx = resp[r0 + x + 1] - 2.0 * center + resp[r0 + x - 1]
      let hyy = resp[rp + x] - 2.0 * center + resp[rm + x]
      let hxy = 0.25 * (resp[rp + x + 1] - resp[rp + x - 1] - resp[rm + x + 1] + resp[rm + x - 1])

      let det_h = hxx * hyy - hxy * hxy
      let mut dx_sub = 0.0
      let mut dy_sub = 0.0
      if det_h.abs() > 1.0e-9 {
        let cand_dx = -(hyy * gx - hxy * gy) / det_h
        let cand_dy = -(-hxy * gx + hxx * gy) / det_h
        if cand_dx.abs() < 0.5 && cand_dy.abs() < 0.5 {
          dx_sub = cand_dx
          dy_sub = cand_dy
        }
      }

      corners.push({
        x,
        y,
        sub_x: x.to_double() + dx_sub,
        sub_y: y.to_double() + dy_sub,
        response: center,
      })
    }
  }

  corners.sort_by(fn(a, b) {
    if b.response > a.response {
      1
    } else if b.response < a.response {
      -1
    } else if a.y != b.y {
      a.y - b.y
    } else {
      a.x - b.x
    }
  })

  if corners.length() > max_corners {
    let trimmed : Array[Corner] = []
    for i = 0; i < max_corners; i = i + 1 {
      trimmed.push(corners[i])
    }
    trimmed
  } else {
    corners
  }
}

/// Counts how many top Harris corners lie within 2 pixels of a Shi-Tomasi corner.
pub fn count_consensus_corners(
  harris_c : Array[Corner],
  st_c : Array[Corner]
) -> Int {
  let mut shared = 0
  for i = 0; i < harris_c.length(); i = i + 1 {
    let ha = harris_c[i]
    for j = 0; j < st_c.length(); j = j + 1 {
      let sb = st_c[j]
      let dx = ha.x - sb.x
      let dy = ha.y - sb.y
      if dx * dx + dy * dy <= 4 {
        shared = shared + 1
        break
      }
    }
  }
  shared
}

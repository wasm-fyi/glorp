///| Wasm 3.0 exception guards imported from sort_exn.wat
extern "wasm" fn sort_guard_pivot(abs_pivot : Double, row : Int) -> Int = "sort_exn" "sort_guard_pivot"

///|
extern "wasm" fn sort_guard_bbox(w : Double, h : Double, det_id : Int) -> Int = "sort_exn" "sort_guard_bbox"

///|
pub fn guard_detection_bbox(b : BBox, det_id : Int) -> BBox raise SortError {
  let ok = sort_guard_bbox(b.w, b.h, det_id)
  if ok < 0 {
    raise InvalidDetection(det_id)
  }
  b
}

///| 8-state Extended Kalman Filter for SORT bounding-box tracking
pub fn ekf_init_track(id : Int, b : BBox) -> Track {
  let s = b.w * b.h
  let r = b.w / (if b.h > 1.0 { b.h } else { 1.0 })
  let x = FixedArray::make(8, 0.0)
  x[0] = b.cx
  x[1] = b.cy
  x[2] = s
  x[3] = r

  let p = FixedArray::make(64, 0.0)
  // Initial position/scale uncertainty and high velocity uncertainty
  p[0 * 8 + 0] = 10.0
  p[1 * 8 + 1] = 10.0
  p[2 * 8 + 2] = 100.0
  p[3 * 8 + 3] = 0.25
  p[4 * 8 + 4] = 400.0
  p[5 * 8 + 5] = 400.0
  p[6 * 8 + 6] = 2500.0
  p[7 * 8 + 7] = 1.0

  {
    id,
    x,
    p,
    hits: 1,
    hit_streak: 1,
    age: 0,
    time_since_update: 0,
    history: [b],
  }
}

///|
pub fn ekf_state_to_bbox(x : FixedArray[Double]) -> BBox {
  let s = if x[2] > 4.0 { x[2] } else { 4.0 }
  let r = if x[3] > 0.1 { x[3] } else { 0.1 }
  let w = (s * r).sqrt()
  let h = (s / r).sqrt()
  { cx: x[0], cy: x[1], w, h }
}

///| Constant-velocity EKF prediction step: x = F*x, P = F*P*F^T + Q
pub fn ekf_predict(tr : Track) -> Unit {
  let x = tr.x
  // State transition with gentle damping on scale-rate to avoid negative area
  if x[2] + x[6] <= 4.0 {
    x[6] = 0.0
  }
  x[0] = x[0] + x[4]
  x[1] = x[1] + x[5]
  x[2] = x[2] + x[6]
  x[3] = x[3] + x[7]
  if x[2] < 4.0 {
    x[2] = 4.0
  }
  if x[3] < 0.15 {
    x[3] = 0.15
  }

  // F has 1 on diagonal and 1 at (0,4), (1,5), (2,6), (3,7)
  let p = tr.p
  let fp = FixedArray::make(64, 0.0)
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      let mut v = p[i * 8 + j]
      if i < 4 {
        v = v + p[(i + 4) * 8 + j]
      }
      fp[i * 8 + j] = v
    }
  }
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      let mut v = fp[i * 8 + j]
      if j < 4 {
        v = v + fp[i * 8 + (j + 4)]
      }
      p[i * 8 + j] = v
    }
  }
  // Process noise Q
  p[0 * 8 + 0] = p[0 * 8 + 0] + 1.5
  p[1 * 8 + 1] = p[1 * 8 + 1] + 1.5
  p[2 * 8 + 2] = p[2 * 8 + 2] + 16.0
  p[3 * 8 + 3] = p[3 * 8 + 3] + 0.005
  p[4 * 8 + 4] = p[4 * 8 + 4] + 0.75
  p[5 * 8 + 5] = p[5 * 8 + 5] + 0.75
  p[6 * 8 + 6] = p[6 * 8 + 6] + 4.0
  p[7 * 8 + 7] = p[7 * 8 + 7] + 0.002

  tr.age = tr.age + 1
  if tr.time_since_update > 0 {
    tr.hit_streak = 0
  }
  tr.time_since_update = tr.time_since_update + 1
}

///| Invert 4x4 matrix with Wasm 3.0 exception guard on near-singular pivots
fn invert_4x4(mat : FixedArray[Double]) -> FixedArray[Double] raise SortError {
  let aug = FixedArray::make(32, 0.0)
  for i = 0; i < 4; i = i + 1 {
    for j = 0; j < 4; j = j + 1 {
      aug[i * 8 + j] = mat[i * 4 + j]
    }
    aug[i * 8 + (4 + i)] = 1.0
  }

  for col = 0; col < 4; col = col + 1 {
    let mut piv = col
    let mut best = aug[col * 8 + col].abs()
    for r = col + 1; r < 4; r = r + 1 {
      let av = aug[r * 8 + col].abs()
      if av > best {
        best = av
        piv = r
      }
    }
    let ok = sort_guard_pivot(best, col)
    if ok < 0 {
      raise SingularInnovation(col)
    }
    if piv != col {
      for k = 0; k < 8; k = k + 1 {
        let tmp = aug[col * 8 + k]
        aug[col * 8 + k] = aug[piv * 8 + k]
        aug[piv * 8 + k] = tmp
      }
    }
    let inv_d = 1.0 / aug[col * 8 + col]
    for k = 0; k < 8; k = k + 1 {
      aug[col * 8 + k] = aug[col * 8 + k] * inv_d
    }
    for r = 0; r < 4; r = r + 1 {
      if r != col {
        let factor = aug[r * 8 + col]
        for k = 0; k < 8; k = k + 1 {
          aug[r * 8 + k] = aug[r * 8 + k] - factor * aug[col * 8 + k]
        }
      }
    }
  }

  let inv = FixedArray::make(16, 0.0)
  for i = 0; i < 4; i = i + 1 {
    for j = 0; j < 4; j = j + 1 {
      inv[i * 4 + j] = aug[i * 8 + (4 + j)]
    }
  }
  inv
}

///| EKF nonlinear measurement update for z = [cx, cy, w, h]
pub fn ekf_update(tr : Track, meas : BBox) -> Int {
  let x = tr.x
  let p = tr.p
  let s = if x[2] > 4.0 { x[2] } else { 4.0 }
  let r = if x[3] > 0.1 { x[3] } else { 0.1 }
  let sqrt_sr = (s * r).sqrt()
  let sqrt_s_over_r = (s / r).sqrt()

  // Measurement residual y = z - h(x)
  let y_res = [
    meas.cx - x[0],
    meas.cy - x[1],
    meas.w - sqrt_sr,
    meas.h - sqrt_s_over_r,
  ]

  // Analytic 4x8 Jacobian H = dh/dx
  let h_jac = FixedArray::make(32, 0.0)
  h_jac[0 * 8 + 0] = 1.0
  h_jac[1 * 8 + 1] = 1.0
  h_jac[2 * 8 + 2] = 0.5 * (r / s).sqrt()
  h_jac[2 * 8 + 3] = 0.5 * (s / r).sqrt()
  h_jac[3 * 8 + 2] = 0.5 / sqrt_sr
  h_jac[3 * 8 + 3] = -0.5 * (s / (r * r * r)).sqrt()

  // PHt = P * H^T (8x4)
  let pht = FixedArray::make(32, 0.0)
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 4; j = j + 1 {
      let mut acc = 0.0
      for k = 0; k < 8; k = k + 1 {
        acc = acc + p[i * 8 + k] * h_jac[j * 8 + k]
      }
      pht[i * 4 + j] = acc
    }
  }

  // S = H * PHt + R (4x4)
  let r_diag = [2.0, 2.0, 3.0, 3.0]
  let s_mat = FixedArray::make(16, 0.0)
  for i = 0; i < 4; i = i + 1 {
    for j = 0; j < 4; j = j + 1 {
      let mut acc = 0.0
      for k = 0; k < 8; k = k + 1 {
        acc = acc + h_jac[i * 8 + k] * pht[k * 4 + j]
      }
      if i == j {
        acc = acc + r_diag[i]
      }
      s_mat[i * 4 + j] = acc
    }
  }

  let mut fallback_used = 0
  let s_inv = invert_4x4(s_mat) catch {
    _ => {
      fallback_used = 1
      let reg = FixedArray::make(16, 0.0)
      for i = 0; i < 4; i = i + 1 {
        reg[i * 4 + i] = 0.25
      }
      reg
    }
  }

  // K = PHt * S^-1 (8x4)
  let k_gain = FixedArray::make(32, 0.0)
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 4; j = j + 1 {
      let mut acc = 0.0
      for k = 0; k < 4; k = k + 1 {
        acc = acc + pht[i * 4 + k] * s_inv[k * 4 + j]
      }
      k_gain[i * 4 + j] = acc
    }
  }

  // Update state: x = x + K * y_res
  for i = 0; i < 8; i = i + 1 {
    let mut delta = 0.0
    for j = 0; j < 4; j = j + 1 {
      delta = delta + k_gain[i * 4 + j] * y_res[j]
    }
    x[i] = x[i] + delta
  }
  if x[2] < 4.0 {
    x[2] = 4.0
  }
  if x[3] < 0.15 {
    x[3] = 0.15
  }

  // Joseph-form covariance update: P = (I - K*H) * P * (I - K*H)^T + K * R * K^T
  let ikh = FixedArray::make(64, 0.0)
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      let mut kh = 0.0
      for k = 0; k < 4; k = k + 1 {
        kh = kh + k_gain[i * 4 + k] * h_jac[k * 8 + j]
      }
      ikh[i * 8 + j] = (if i == j { 1.0 } else { 0.0 }) - kh
    }
  }
  let tmp = FixedArray::make(64, 0.0)
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      let mut acc = 0.0
      for k = 0; k < 8; k = k + 1 {
        acc = acc + ikh[i * 8 + k] * p[k * 8 + j]
      }
      tmp[i * 8 + j] = acc
    }
  }
  for i = 0; i < 8; i = i + 1 {
    for j = 0; j < 8; j = j + 1 {
      let mut acc = 0.0
      for k = 0; k < 8; k = k + 1 {
        acc = acc + tmp[i * 8 + k] * ikh[j * 8 + k]
      }
      for k = 0; k < 4; k = k + 1 {
        acc = acc + k_gain[i * 4 + k] * r_diag[k] * k_gain[j * 4 + k]
      }
      p[i * 8 + j] = acc
    }
  }

  tr.hits = tr.hits + 1
  tr.hit_streak = tr.hit_streak + 1
  tr.time_since_update = 0
  tr.history.push(ekf_state_to_bbox(x))
  fallback_used
}

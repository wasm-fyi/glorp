///| O(N^3) Kuhn-Munkres / Jonker-Volgenant Hungarian linear assignment solver
pub struct AssignmentResult {
  matches : Array[(Int, Int)]
  unmatched_tracks : Array[Int]
  unmatched_dets : Array[Int]
}

///|
pub fn hungarian_associate(
  tracks : Array[Track],
  dets : Array[Detection],
  iou_threshold : Double,
) -> AssignmentResult {
  let n_trk = tracks.length()
  let n_det = dets.length()
  if n_trk == 0 || n_det == 0 {
    let ut : Array[Int] = []
    for i = 0; i < n_trk; i = i + 1 {
      ut.push(i)
    }
    let ud : Array[Int] = []
    for j = 0; j < n_det; j = j + 1 {
      ud.push(j)
    }
    return { matches: [], unmatched_tracks: ut, unmatched_dets: ud }
  }

  let dim = if n_trk > n_det { n_trk } else { n_det }
  // 1-indexed potentials u[0..dim], v[0..dim], p[0..dim], way[0..dim]
  let n1 = dim + 1
  let cost = FixedArray::make(n1 * n1, 10.0)
  let iou_mat = FixedArray::make(n_trk * n_det, 0.0)

  for i = 0; i < n_trk; i = i + 1 {
    let pred_box = ekf_state_to_bbox(tracks[i].x)
    for j = 0; j < n_det; j = j + 1 {
      let iou = bbox_iou(pred_box, dets[j].bbox)
      iou_mat[i * n_det + j] = iou
      cost[(i + 1) * n1 + (j + 1)] = 1.0 - iou
    }
  }

  let u = FixedArray::make(n1, 0.0)
  let v = FixedArray::make(n1, 0.0)
  let p = FixedArray::make(n1, 0)
  let way = FixedArray::make(n1, 0)

  for i = 1; i <= dim; i = i + 1 {
    p[0] = i
    let mut j0 = 0
    let minv = FixedArray::make(n1, 1.0e18)
    let used = FixedArray::make(n1, false)
    while true {
      used[j0] = true
      let i0 = p[j0]
      let mut delta = 1.0e18
      let mut j1 = 0
      for j = 1; j <= dim; j = j + 1 {
        if !used[j] {
          let cur = cost[i0 * n1 + j] - u[i0] - v[j]
          if cur < minv[j] {
            minv[j] = cur
            way[j] = j0
          }
          if minv[j] < delta {
            delta = minv[j]
            j1 = j
          }
        }
      }
      for j = 0; j <= dim; j = j + 1 {
        if used[j] {
          u[p[j]] = u[p[j]] + delta
          v[j] = v[j] - delta
        } else {
          minv[j] = minv[j] - delta
        }
      }
      j0 = j1
      if p[j0] == 0 {
        break
      }
    }
    while true {
      let j1 = way[j0]
      p[j0] = p[j1]
      j0 = j1
      if j0 == 0 {
        break
      }
    }
  }

  let trk_matched = FixedArray::make(n_trk, false)
  let det_matched = FixedArray::make(n_det, false)
  let matches : Array[(Int, Int)] = []

  for j = 1; j <= dim; j = j + 1 {
    let i = p[j]
    if i >= 1 && i <= n_trk && j >= 1 && j <= n_det {
      let ti = i - 1
      let dj = j - 1
      if iou_mat[ti * n_det + dj] >= iou_threshold {
        matches.push((ti, dj))
        trk_matched[ti] = true
        det_matched[dj] = true
      }
    }
  }

  let unmatched_tracks : Array[Int] = []
  for i = 0; i < n_trk; i = i + 1 {
    if !trk_matched[i] {
      unmatched_tracks.push(i)
    }
  }
  let unmatched_dets : Array[Int] = []
  for j = 0; j < n_det; j = j + 1 {
    if !det_matched[j] {
      unmatched_dets.push(j)
    }
  }

  { matches, unmatched_tracks, unmatched_dets }
}

///| GC-managed SORT Multi-Object Tracker
pub struct SortTracker {
  mut next_id : Int
  max_age : Int
  min_hits : Int
  iou_threshold : Double
  mut tracks : Array[Track]
  retired_tracks : Array[Track]
  mut rejected_dets : Int
  mut singular_recoveries : Int
}

///|
pub fn SortTracker::new(
  max_age : Int,
  min_hits : Int,
  iou_threshold : Double,
) -> SortTracker {
  {
    next_id: 1,
    max_age,
    min_hits,
    iou_threshold,
    tracks: [],
    retired_tracks: [],
    rejected_dets: 0,
    singular_recoveries: 0,
  }
}

///|
pub fn SortTracker::step(
  self : SortTracker,
  raw_dets : Array[Detection],
) -> Array[(Int, BBox)] {
  // Filter degenerate detections via Wasm 3.0 exception guard
  let valid_dets : Array[Detection] = []
  for idx = 0; idx < raw_dets.length(); idx = idx + 1 {
    let d = raw_dets[idx]
    let ok_box : BBox? = Some(guard_detection_bbox(d.bbox, idx)) catch {
      _ => {
        self.rejected_dets = self.rejected_dets + 1
        None
      }
    }
    match ok_box {
      Some(b) => valid_dets.push({ bbox: b, score: d.score })
      None => ()
    }
  }

  // 1. Predict existing tracks forward
  for i = 0; i < self.tracks.length(); i = i + 1 {
    ekf_predict(self.tracks[i])
  }

  // 2. Associate predictions with detections via Hungarian IoU solver
  let assoc = hungarian_associate(self.tracks, valid_dets, self.iou_threshold)

  // 3. EKF update matched tracks
  for m = 0; m < assoc.matches.length(); m = m + 1 {
    let (ti, dj) = assoc.matches[m]
    let fb = ekf_update(self.tracks[ti], valid_dets[dj].bbox)
    self.singular_recoveries = self.singular_recoveries + fb
  }

  // 4. Spawn new tentative tracks for unmatched detections
  for k = 0; k < assoc.unmatched_dets.length(); k = k + 1 {
    let dj = assoc.unmatched_dets[k]
    let tr = ekf_init_track(self.next_id, valid_dets[dj].bbox)
    self.next_id = self.next_id + 1
    self.tracks.push(tr)
  }

  // 5. Collect confirmed outputs and prune expired tracks into retired archive
  let active_out : Array[(Int, BBox)] = []
  let kept : Array[Track] = []
  for i = 0; i < self.tracks.length(); i = i + 1 {
    let tr = self.tracks[i]
    if tr.time_since_update <= self.max_age {
      if tr.time_since_update == 0 && (tr.hits >= self.min_hits || tr.age <= self.min_hits) {
        active_out.push((tr.id, ekf_state_to_bbox(tr.x)))
      }
      kept.push(tr)
    } else {
      self.retired_tracks.push(tr)
    }
  }
  self.tracks = kept
  active_out
}

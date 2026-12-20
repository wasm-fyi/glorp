// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
///|
pub fn benchmark() -> Int {
  let active_heap : FixedArray[Int] = FixedArray::make(2048, 0)
  let start_heads : FixedArray[Int] = FixedArray::make(720, 0)
  let event_links : FixedArray[Int] = FixedArray::make(2048, 0)
  let release_times : FixedArray[Int] = FixedArray::make(2048, 0)
  let mut digest = 17
  let mut day = 0
  while (day < 24) {
    let mut minute = 0
    while (minute < 720) {
      start_heads[minute] = 0
      minute = minute + 1
    }
    let mut event_id = 1
    while (event_id < 2048) {
      let mut start = (event_id * 101 + (event_id % 17) * day * 13) % 720
      if (event_id % 5 < 2) {
        start = 220 + event_id % 96
      }
      event_links[event_id] = start_heads[start]
      start_heads[start] = event_id
      release_times[event_id] = start + 5 + (event_id * 19 + day * 11) % 125
      event_id = event_id + 1
    }
    let mut used = 0
    let mut peak = 0
    minute = 0
    while (minute < 720) {
      let mut removing = 1
      while (removing > 0) {
        if (used == 0) {
          removing = 0
        } else if (active_heap[0] > minute) {
          removing = 0
        } else {
          used = used - 1
          let replacement = active_heap[used]
          let mut slot = 0
          let mut fixing = 1
          while (fixing > 0) {
            let mut child = 2 * slot + 1
            if (child >= used) {
              fixing = 0
            } else {
              if (child + 1 < used) {
                if (active_heap[child + 1] < active_heap[child]) {
                  child = child + 1
                }
              }
              if (active_heap[child] >= replacement) {
                fixing = 0
              } else {
                active_heap[slot] = active_heap[child]
                slot = child
              }
            }
          }
          active_heap[slot] = replacement
        }
      }
      event_id = start_heads[minute]
      while (event_id > 0) {
        let release = release_times[event_id]
        let mut slot = used
        let mut fixing = 1
        while (slot > 0 && fixing > 0) {
          let parent = (slot - 1) / 2
          if (active_heap[parent] <= release) {
            fixing = 0
          } else {
            active_heap[slot] = active_heap[parent]
            slot = parent
          }
        }
        active_heap[slot] = release
        used = used + 1
        if (used > peak) {
          peak = used
        }
        event_id = event_links[event_id]
      }
      digest = mix(digest, used)
      minute = minute + 1
    }
    digest = mix(digest, peak)
    day = day + 1
  }
  return digest
}

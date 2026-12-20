module main

__global (
    active_heap []int
    start_heads []int
    event_links []int
    release_times []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
@[export: 'benchmark']
fn benchmark() int {
    if active_heap.len == 0 {
        active_heap = []int{len: 2048, init: 0}
    }
    if start_heads.len == 0 {
        start_heads = []int{len: 720, init: 0}
    }
    if event_links.len == 0 {
        event_links = []int{len: 2048, init: 0}
    }
    if release_times.len == 0 {
        release_times = []int{len: 2048, init: 0}
    }
  mut digest := 17
  mut day := 0
  for day < 24 {
    mut minute := 0
    for minute < 720 {
      start_heads[minute] = 0
      minute = minute + 1
    }
    mut event_id := 1
    for event_id < 2048 {
      mut start := (event_id * 101 + (event_id % 17) * day * 13) % 720
      if event_id % 5 < 2 {
        start = 220 + event_id % 96
      }
      event_links[event_id] = start_heads[start]
      start_heads[start] = event_id
      release_times[event_id] = start + 5 + (event_id * 19 + day * 11) % 125
      event_id = event_id + 1
    }
    mut used := 0
    mut peak := 0
    minute = 0
    for minute < 720 {
      mut removing := 1
      for removing > 0 {
        if used == 0 {
          removing = 0
        } else if active_heap[0] > minute {
          removing = 0
        } else {
          used = used - 1
          mut replacement := active_heap[used]
          mut slot := 0
          mut fixing := 1
          for fixing > 0 {
            mut child := 2 * slot + 1
            if child >= used {
              fixing = 0
            } else {
              if child + 1 < used {
                if active_heap[child + 1] < active_heap[child] {
                  child = child + 1
                }
              }
              if active_heap[child] >= replacement {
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
      for event_id > 0 {
        mut release := release_times[event_id]
        mut slot := used
        mut fixing := 1
        for slot > 0 && fixing > 0 {
          mut parent := (slot - 1) / 2
          if active_heap[parent] <= release {
            fixing = 0
          } else {
            active_heap[slot] = active_heap[parent]
            slot = parent
          }
        }
        active_heap[slot] = release
        used = used + 1
        if used > peak {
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

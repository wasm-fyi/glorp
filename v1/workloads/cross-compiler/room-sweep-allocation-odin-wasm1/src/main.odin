package main

active_heap: [2048]i32
start_heads: [720]i32
event_links: [2048]i32
release_times: [2048]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  day: i32 = 0
  for (day < 24) {
    minute: i32 = 0
    for (minute < 720) {
      start_heads[minute] = 0
      minute = minute + 1
    }
    event_id: i32 = 1
    for (event_id < 2048) {
      start: i32 = (event_id * 101 + (event_id % 17) * day * 13) % 720
      if (event_id % 5 < 2) {
        start = 220 + event_id % 96
      }
      event_links[event_id] = start_heads[start]
      start_heads[start] = event_id
      release_times[event_id] = start + 5 + (event_id * 19 + day * 11) % 125
      event_id = event_id + 1
    }
    used: i32 = 0
    peak: i32 = 0
    minute = 0
    for (minute < 720) {
      removing: i32 = 1
      for (removing > 0) {
        if (used == 0) {
          removing = 0
        } else if (active_heap[0] > minute) {
          removing = 0
        } else {
          used = used - 1
          replacement: i32 = active_heap[used]
          slot: i32 = 0
          fixing: i32 = 1
          for (fixing > 0) {
            child: i32 = 2 * slot + 1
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
      for (event_id > 0) {
        release: i32 = release_times[event_id]
        slot: i32 = used
        fixing: i32 = 1
        for (slot > 0 && fixing > 0) {
          parent: i32 = (slot - 1) / 2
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

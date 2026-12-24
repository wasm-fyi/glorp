function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
const active_heap = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)
const start_heads = new Int32Array(new ArrayBuffer(4 * 720), 0, 720)
const event_links = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)
const release_times = new Int32Array(new ArrayBuffer(4 * 2048), 0, 2048)

function __workloadChecksum() {
  let digest = 17
  let day = 0
  while (day < 24) {
    let minute = 0
    while (minute < 720) {
      start_heads[minute] = 0
      minute = minute + 1
    }
    let event_id = 1
    while (event_id < 2048) {
      let start = (event_id * 101 + (event_id % 17) * day * 13) % 720
      if (event_id % 5 < 2) {
        start = 220 + event_id % 96
      }
      event_links[event_id] = start_heads[start]
      start_heads[start] = event_id
      release_times[event_id] = start + 5 + (event_id * 19 + day * 11) % 125
      event_id = event_id + 1
    }
    let used = 0
    let peak = 0
    minute = 0
    while (minute < 720) {
      let removing = 1
      while (removing > 0) {
        if (used == 0) {
          removing = 0
        } else if (active_heap[0] > minute) {
          removing = 0
        } else {
          used = used - 1
          let replacement = active_heap[used]
          let slot = 0
          let fixing = 1
          while (fixing > 0) {
            let child = 2 * slot + 1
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
        let slot = used
        let fixing = 1
        while (slot > 0 && fixing > 0) {
          let parent = quot(slot - 1, 2)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}

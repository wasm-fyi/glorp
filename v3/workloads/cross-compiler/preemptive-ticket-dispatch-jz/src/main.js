function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
const queue_head = new Int32Array(new ArrayBuffer(4 * 8), 0, 8)
const queue_tail = new Int32Array(new ArrayBuffer(4 * 8), 0, 8)
const remaining = new Int32Array(new ArrayBuffer(4 * 8193), 0, 8193)
const arrival = new Int32Array(new ArrayBuffer(4 * 8193), 0, 8193)
const next_ticket = new Int32Array(new ArrayBuffer(4 * 8193), 0, 8193)
const promoted = new Int32Array(new ArrayBuffer(4 * 8193), 0, 8193)

function __workloadChecksum() {
  let digest = 17
  let desk = 0
  while (desk < 34) {
    let queue_id = 0
    while (queue_id < 8) {
      queue_head[queue_id] = 0
      queue_tail[queue_id] = 0
      queue_id = queue_id + 1
    }
    let next_id = 1
    let tick = 0
    let finished = 0
    let waiting = 0
    while (tick < 4880) {
      if ((tick * 19 + desk * 17) % 13 < 4) {
        let ticket = next_id
        next_id = next_id + 1
        queue_id = (ticket * 71 + quot(ticket, 17) * 53 + desk * 31) % 8
        remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13
        arrival[ticket] = tick
        promoted[ticket] = 0
        next_ticket[ticket] = 0
        if (queue_head[queue_id] == 0) {
          queue_head[queue_id] = ticket
        } else {
          let tail_pos = queue_tail[queue_id]
          next_ticket[tail_pos] = ticket
        }
        queue_tail[queue_id] = ticket
      }
      queue_id = 7
      while (queue_id > 0) {
        let ticket = queue_head[queue_id]
        if (ticket > 0 && tick - arrival[ticket] > 240 - 17 * queue_id) {
          queue_head[queue_id] = next_ticket[ticket]
          if (queue_head[queue_id] == 0) {
            queue_tail[queue_id] = 0
          }
          next_ticket[ticket] = 0
          promoted[ticket] = promoted[ticket] + 1
          let faster = queue_id - 1
          if (queue_head[faster] == 0) {
            queue_head[faster] = ticket
          } else {
            let tail_pos = queue_tail[faster]
            next_ticket[tail_pos] = ticket
          }
          queue_tail[faster] = ticket
        }
        queue_id = queue_id - 1
      }
      queue_id = 0
      let scheduled = 0
      while (queue_id < 8 && scheduled == 0) {
        if (queue_head[queue_id] != 0) {
          scheduled = queue_id + 1
        }
        queue_id = queue_id + 1
      }
      if (scheduled > 0) {
        queue_id = scheduled - 1
        let ticket = queue_head[queue_id]
        remaining[ticket] = remaining[ticket] - 1
        queue_head[queue_id] = next_ticket[ticket]
        if (queue_head[queue_id] == 0) {
          queue_tail[queue_id] = 0
        }
        if (remaining[ticket] == 0) {
          finished = finished + 1
          waiting = waiting + tick - arrival[ticket]
          digest = mix(digest, ticket)
          digest = mix(digest, promoted[ticket])
        } else {
          next_ticket[ticket] = 0
          if (queue_head[queue_id] == 0) {
            queue_head[queue_id] = ticket
          } else {
            let tail_pos = queue_tail[queue_id]
            next_ticket[tail_pos] = ticket
          }
          queue_tail[queue_id] = ticket
        }
      }
      tick = tick + 1
    }
    digest = mix(digest, finished)
    digest = mix(digest, waiting)
    desk = desk + 1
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

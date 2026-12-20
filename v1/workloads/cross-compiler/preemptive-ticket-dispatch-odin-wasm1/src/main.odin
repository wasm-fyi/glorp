package main

queue_head: [8]i32
queue_tail: [8]i32
remaining: [8193]i32
arrival: [8193]i32
next_ticket: [8193]i32
promoted: [8193]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  desk: i32 = 0
  for (desk < 34) {
    queue_id: i32 = 0
    for (queue_id < 8) {
      queue_head[queue_id] = 0
      queue_tail[queue_id] = 0
      queue_id = queue_id + 1
    }
    next_id: i32 = 1
    tick: i32 = 0
    finished: i32 = 0
    waiting: i32 = 0
    for (tick < 4880) {
      if ((tick * 19 + desk * 17) % 13 < 4) {
        ticket: i32 = next_id
        next_id = next_id + 1
        queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8
        remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13
        arrival[ticket] = tick
        promoted[ticket] = 0
        next_ticket[ticket] = 0
        if (queue_head[queue_id] == 0) {
          queue_head[queue_id] = ticket
        } else {
          tail_pos: i32 = queue_tail[queue_id]
          next_ticket[tail_pos] = ticket
        }
        queue_tail[queue_id] = ticket
      }
      queue_id = 7
      for (queue_id > 0) {
        ticket: i32 = queue_head[queue_id]
        if (ticket > 0 && tick - arrival[ticket] > 240 - 17 * queue_id) {
          queue_head[queue_id] = next_ticket[ticket]
          if (queue_head[queue_id] == 0) {
            queue_tail[queue_id] = 0
          }
          next_ticket[ticket] = 0
          promoted[ticket] = promoted[ticket] + 1
          faster: i32 = queue_id - 1
          if (queue_head[faster] == 0) {
            queue_head[faster] = ticket
          } else {
            tail_pos: i32 = queue_tail[faster]
            next_ticket[tail_pos] = ticket
          }
          queue_tail[faster] = ticket
        }
        queue_id = queue_id - 1
      }
      queue_id = 0
      scheduled: i32 = 0
      for (queue_id < 8 && scheduled == 0) {
        if (queue_head[queue_id] != 0) {
          scheduled = queue_id + 1
        }
        queue_id = queue_id + 1
      }
      if (scheduled > 0) {
        queue_id = scheduled - 1
        ticket: i32 = queue_head[queue_id]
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
            tail_pos: i32 = queue_tail[queue_id]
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

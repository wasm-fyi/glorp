module main

__global (
    queue_head []int
    queue_tail []int
    remaining []int
    arrival []int
    next_ticket []int
    promoted []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
@[export: 'benchmark']
fn benchmark() int {
    if queue_head.len == 0 {
        queue_head = []int{len: 8, init: 0}
    }
    if queue_tail.len == 0 {
        queue_tail = []int{len: 8, init: 0}
    }
    if remaining.len == 0 {
        remaining = []int{len: 8193, init: 0}
    }
    if arrival.len == 0 {
        arrival = []int{len: 8193, init: 0}
    }
    if next_ticket.len == 0 {
        next_ticket = []int{len: 8193, init: 0}
    }
    if promoted.len == 0 {
        promoted = []int{len: 8193, init: 0}
    }
  mut digest := 17
  mut desk := 0
  for desk < 34 {
    mut queue_id := 0
    for queue_id < 8 {
      queue_head[queue_id] = 0
      queue_tail[queue_id] = 0
      queue_id = queue_id + 1
    }
    mut next_id := 1
    mut tick := 0
    mut finished := 0
    mut waiting := 0
    for tick < 4880 {
      if (tick * 19 + desk * 17) % 13 < 4 {
        mut ticket := next_id
        next_id = next_id + 1
        queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8
        remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13
        arrival[ticket] = tick
        promoted[ticket] = 0
        next_ticket[ticket] = 0
        if queue_head[queue_id] == 0 {
          queue_head[queue_id] = ticket
        } else {
          mut tail_pos := queue_tail[queue_id]
          next_ticket[tail_pos] = ticket
        }
        queue_tail[queue_id] = ticket
      }
      queue_id = 7
      for queue_id > 0 {
        mut ticket := queue_head[queue_id]
        if ticket > 0 && tick - arrival[ticket] > 240 - 17 * queue_id {
          queue_head[queue_id] = next_ticket[ticket]
          if queue_head[queue_id] == 0 {
            queue_tail[queue_id] = 0
          }
          next_ticket[ticket] = 0
          promoted[ticket] = promoted[ticket] + 1
          mut faster := queue_id - 1
          if queue_head[faster] == 0 {
            queue_head[faster] = ticket
          } else {
            mut tail_pos := queue_tail[faster]
            next_ticket[tail_pos] = ticket
          }
          queue_tail[faster] = ticket
        }
        queue_id = queue_id - 1
      }
      queue_id = 0
      mut scheduled := 0
      for queue_id < 8 && scheduled == 0 {
        if queue_head[queue_id] != 0 {
          scheduled = queue_id + 1
        }
        queue_id = queue_id + 1
      }
      if scheduled > 0 {
        queue_id = scheduled - 1
        mut ticket := queue_head[queue_id]
        remaining[ticket] = remaining[ticket] - 1
        queue_head[queue_id] = next_ticket[ticket]
        if queue_head[queue_id] == 0 {
          queue_tail[queue_id] = 0
        }
        if remaining[ticket] == 0 {
          finished = finished + 1
          waiting = waiting + tick - arrival[ticket]
          digest = mix(digest, ticket)
          digest = mix(digest, promoted[ticket])
        } else {
          next_ticket[ticket] = 0
          if queue_head[queue_id] == 0 {
            queue_head[queue_id] = ticket
          } else {
            mut tail_pos := queue_tail[queue_id]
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

private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
private var queue_head = InlineArray<8, Int32>(repeating: 0)
private var queue_tail = InlineArray<8, Int32>(repeating: 0)
private var remaining = InlineArray<8193, Int32>(repeating: 0)
private var arrival = InlineArray<8193, Int32>(repeating: 0)
private var next_ticket = InlineArray<8193, Int32>(repeating: 0)
private var promoted = InlineArray<8193, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var desk: Int32 = 0
  while (desk < 34) {
    var queue_id: Int32 = 0
    while (queue_id < 8) {
      queue_head[Int(queue_id)] = 0
      queue_tail[Int(queue_id)] = 0
      queue_id = queue_id + 1
    }
    var next_id: Int32 = 1
    var tick: Int32 = 0
    var finished: Int32 = 0
    var waiting: Int32 = 0
    while (tick < 4880) {
      if ((tick * 19 + desk * 17) % 13 < 4) {
        var ticket: Int32 = next_id
        next_id = next_id + 1
        queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8
        remaining[Int(ticket)] = 1 + (ticket * 43 + desk * 17) % 13
        arrival[Int(ticket)] = tick
        promoted[Int(ticket)] = 0
        next_ticket[Int(ticket)] = 0
        if (queue_head[Int(queue_id)] == 0) {
          queue_head[Int(queue_id)] = ticket
        } else {
          var tail_pos: Int32 = queue_tail[Int(queue_id)]
          next_ticket[Int(tail_pos)] = ticket
        }
        queue_tail[Int(queue_id)] = ticket
      }
      queue_id = 7
      while (queue_id > 0) {
        var ticket: Int32 = queue_head[Int(queue_id)]
        if (ticket > 0 && tick - arrival[Int(ticket)] > 240 - 17 * queue_id) {
          queue_head[Int(queue_id)] = next_ticket[Int(ticket)]
          if (queue_head[Int(queue_id)] == 0) {
            queue_tail[Int(queue_id)] = 0
          }
          next_ticket[Int(ticket)] = 0
          promoted[Int(ticket)] = promoted[Int(ticket)] + 1
          var faster: Int32 = queue_id - 1
          if (queue_head[Int(faster)] == 0) {
            queue_head[Int(faster)] = ticket
          } else {
            var tail_pos: Int32 = queue_tail[Int(faster)]
            next_ticket[Int(tail_pos)] = ticket
          }
          queue_tail[Int(faster)] = ticket
        }
        queue_id = queue_id - 1
      }
      queue_id = 0
      var scheduled: Int32 = 0
      while (queue_id < 8 && scheduled == 0) {
        if (queue_head[Int(queue_id)] != 0) {
          scheduled = queue_id + 1
        }
        queue_id = queue_id + 1
      }
      if (scheduled > 0) {
        queue_id = scheduled - 1
        var ticket: Int32 = queue_head[Int(queue_id)]
        remaining[Int(ticket)] = remaining[Int(ticket)] - 1
        queue_head[Int(queue_id)] = next_ticket[Int(ticket)]
        if (queue_head[Int(queue_id)] == 0) {
          queue_tail[Int(queue_id)] = 0
        }
        if (remaining[Int(ticket)] == 0) {
          finished = finished + 1
          waiting = waiting + tick - arrival[Int(ticket)]
          digest = mix(digest, ticket)
          digest = mix(digest, promoted[Int(ticket)])
        } else {
          next_ticket[Int(ticket)] = 0
          if (queue_head[Int(queue_id)] == 0) {
            queue_head[Int(queue_id)] = ticket
          } else {
            var tail_pos: Int32 = queue_tail[Int(queue_id)]
            next_ticket[Int(tail_pos)] = ticket
          }
          queue_tail[Int(queue_id)] = ticket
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

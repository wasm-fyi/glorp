package main

var queue_head [8]int32
var queue_tail [8]int32
var remaining [8193]int32
var arrival [8193]int32
var next_ticket [8193]int32
var promoted [8193]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var desk int32 = 0
  for (desk < 34) {
    var queue_id int32 = 0
    for (queue_id < 8) {
      queue_head[queue_id] = 0
      queue_tail[queue_id] = 0
      queue_id = queue_id + 1
    }
    var next_id int32 = 1
    var tick int32 = 0
    var finished int32 = 0
    var waiting int32 = 0
    for (tick < 4880) {
      if ((tick * 19 + desk * 17) % 13 < 4) {
        var ticket int32 = next_id
        next_id = next_id + 1
        queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8
        remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13
        arrival[ticket] = tick
        promoted[ticket] = 0
        next_ticket[ticket] = 0
        if (queue_head[queue_id] == 0) {
          queue_head[queue_id] = ticket
        } else {
          var tail_pos int32 = queue_tail[queue_id]
          next_ticket[tail_pos] = ticket
        }
        queue_tail[queue_id] = ticket
      }
      queue_id = 7
      for (queue_id > 0) {
        var ticket int32 = queue_head[queue_id]
        if (ticket > 0 && tick - arrival[ticket] > 240 - 17 * queue_id) {
          queue_head[queue_id] = next_ticket[ticket]
          if (queue_head[queue_id] == 0) {
            queue_tail[queue_id] = 0
          }
          next_ticket[ticket] = 0
          promoted[ticket] = promoted[ticket] + 1
          var faster int32 = queue_id - 1
          if (queue_head[faster] == 0) {
            queue_head[faster] = ticket
          } else {
            var tail_pos int32 = queue_tail[faster]
            next_ticket[tail_pos] = ticket
          }
          queue_tail[faster] = ticket
        }
        queue_id = queue_id - 1
      }
      queue_id = 0
      var scheduled int32 = 0
      for (queue_id < 8 && scheduled == 0) {
        if (queue_head[queue_id] != 0) {
          scheduled = queue_id + 1
        }
        queue_id = queue_id + 1
      }
      if (scheduled > 0) {
        queue_id = scheduled - 1
        var ticket int32 = queue_head[queue_id]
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
            var tail_pos int32 = queue_tail[queue_id]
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

func main() {}

import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
  private val queue_head = new Array[Int](8)
  private val queue_tail = new Array[Int](8)
  private val remaining = new Array[Int](8193)
  private val arrival = new Array[Int](8193)
  private val next_ticket = new Array[Int](8193)
  private val promoted = new Array[Int](8193)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var desk = 0
    while (desk < 34) {
      var queue_id = 0
      while (queue_id < 8) {
        queue_head(queue_id) = 0
        queue_tail(queue_id) = 0
        queue_id = queue_id + 1
      }
      var next_id = 1
      var tick = 0
      var finished = 0
      var waiting = 0
      while (tick < 4880) {
        if ((tick * 19 + desk * 17) % 13 < 4) {
          var ticket = next_id
          next_id = next_id + 1
          queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8
          remaining(ticket) = 1 + (ticket * 43 + desk * 17) % 13
          arrival(ticket) = tick
          promoted(ticket) = 0
          next_ticket(ticket) = 0
          if (queue_head(queue_id) == 0) {
            queue_head(queue_id) = ticket
          } else {
            var tail_pos = queue_tail(queue_id)
            next_ticket(tail_pos) = ticket
          }
          queue_tail(queue_id) = ticket
        }
        queue_id = 7
        while (queue_id > 0) {
          var ticket = queue_head(queue_id)
          if (ticket > 0 && tick - arrival(ticket) > 240 - 17 * queue_id) {
            queue_head(queue_id) = next_ticket(ticket)
            if (queue_head(queue_id) == 0) {
              queue_tail(queue_id) = 0
            }
            next_ticket(ticket) = 0
            promoted(ticket) = promoted(ticket) + 1
            var faster = queue_id - 1
            if (queue_head(faster) == 0) {
              queue_head(faster) = ticket
            } else {
              var tail_pos = queue_tail(faster)
              next_ticket(tail_pos) = ticket
            }
            queue_tail(faster) = ticket
          }
          queue_id = queue_id - 1
        }
        queue_id = 0
        var scheduled = 0
        while (queue_id < 8 && scheduled == 0) {
          if (queue_head(queue_id) != 0) {
            scheduled = queue_id + 1
          }
          queue_id = queue_id + 1
        }
        if (scheduled > 0) {
          queue_id = scheduled - 1
          var ticket = queue_head(queue_id)
          remaining(ticket) = remaining(ticket) - 1
          queue_head(queue_id) = next_ticket(ticket)
          if (queue_head(queue_id) == 0) {
            queue_tail(queue_id) = 0
          }
          if (remaining(ticket) == 0) {
            finished = finished + 1
            waiting = waiting + tick - arrival(ticket)
            digest = mix(digest, ticket)
            digest = mix(digest, promoted(ticket))
          } else {
            next_ticket(ticket) = 0
            if (queue_head(queue_id) == 0) {
              queue_head(queue_id) = ticket
            } else {
              var tail_pos = queue_tail(queue_id)
              next_ticket(tail_pos) = ticket
            }
            queue_tail(queue_id) = ticket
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
}

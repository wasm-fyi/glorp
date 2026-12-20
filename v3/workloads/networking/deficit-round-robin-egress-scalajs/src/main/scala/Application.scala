import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_ringLength = new Array[Int](1536)
  private val v_ringArrival = new Array[Int](1536)
  private val v_head = new Array[Int](24)
  private val v_size = new Array[Int](24)
  private val v_deficit = new Array[Int](24)
  private val v_dropped = new Array[Int](24)
  private val v_transmitted = new Array[Int](24)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_link = 0
      while ((v_link < 27)) {
        locally {
          var v_queue = 0
          while ((v_queue < 24)) {
            v_head(v_queue) = 0
            v_size(v_queue) = 0
            v_deficit(v_queue) = 0
            v_dropped(v_queue) = 0
            v_transmitted(v_queue) = 0
            v_queue += 1
          }
        }
        var v_cursor = 0
        locally {
          var v_tick = 0
          while ((v_tick < 553)) {
            locally {
              var v_queue = 0
              while ((v_queue < 24)) {
                var v_arrivalCount = (((((v_queue * 17) + (v_tick * 19)) + ((v_tick / 7) * 43)) + (v_link * 23)) % 5)
                locally {
                  var v_arrival = 0
                  while ((v_arrival < v_arrivalCount)) {
                    var v_packet = (53 + (((((v_tick * 37) + (113 * v_queue)) + (v_arrival * 89)) + (v_link * 61)) % 1217))
                    if ((v_size(v_queue) == 64)) {
                      v_dropped(v_queue) += 1
                    } else {
                      var v_slot = ((64 * v_queue) + ((v_head(v_queue) + v_size(v_queue)) % 64))
                      v_ringLength(v_slot) = v_packet
                      v_ringArrival(v_slot) = v_tick
                      v_size(v_queue) += 1
                    }
                    v_arrival += 1
                  }
                }
                v_queue += 1
              }
            }
            var v_capacity = (6589 + (((v_tick * 137) + (v_link * 317)) % 5231))
            locally {
              var v_visited = 0
              while ((v_visited < 24)) {
                var v_queue = ((v_cursor + v_visited) % 24)
                var v_quantum = ((170 + (59 * (v_queue % 7))) + (v_link % 17))
                var v_limit = (17 + (v_queue % 13))
                if ((v_size(v_queue) > 0)) {
                  v_deficit(v_queue) += v_quantum
                }
                var v_sending = 1
                locally {
                  while (((v_size(v_queue) > 0) && (v_sending == 1))) {
                    var v_slot = ((64 * v_queue) + v_head(v_queue))
                    var v_age = (v_tick - v_ringArrival(v_slot))
                    var v_length = v_ringLength(v_slot)
                    if ((v_age > v_limit)) {
                      v_dropped(v_queue) += 1
                      v_head(v_queue) = ((v_head(v_queue) + 1) % 64)
                      v_size(v_queue) -= 1
                    } else {
                      if (((v_length > v_deficit(v_queue)) || (v_length > v_capacity))) {
                        v_sending = 0
                      } else {
                        v_deficit(v_queue) -= v_length
                        v_capacity -= v_length
                        v_transmitted(v_queue) += v_length
                        v_digest = (((((31 * v_digest) + v_length) + (13 * v_queue)) + (7 * v_age)) % 16777213)
                        v_head(v_queue) = ((v_head(v_queue) + 1) % 64)
                        v_size(v_queue) -= 1
                      }
                    }
                  }
                }
                if ((v_size(v_queue) == 0)) {
                  v_deficit(v_queue) = 0
                }
                v_visited += 1
              }
            }
            v_cursor = ((v_cursor + 1) % 24)
            v_tick += 1
          }
        }
        locally {
          var v_queue = 0
          while ((v_queue < 24)) {
            v_digest = (((((31 * v_digest) + v_transmitted(v_queue)) + (11 * v_dropped(v_queue))) + (7 * v_size(v_queue))) % 16777213)
            v_queue += 1
          }
        }
        v_link += 1
      }
    }
    return v_digest
  }
}

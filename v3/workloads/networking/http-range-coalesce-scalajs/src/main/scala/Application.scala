import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_begin_at = new Array[Int](37)
  private val v_end_at = new Array[Int](37)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_request = 0
      while ((v_request < 551)) {
        var v_size = (1700 + (((v_request * 31) + ((v_request / 17) * 41)) % 9711))
        var v_valid = 0
        locally {
          var v_range_index = 0
          while ((v_range_index < 37)) {
            var advance2 = true
            var v_span = (17 + (((v_range_index * 43) + (v_request * 7)) % 510))
            var v_start = (((v_range_index * 187) + (v_request * 301)) % (v_size + 870))
            var v_finish = (v_start + v_span)
            if ((((v_range_index + v_request) % 13) == 1)) {
              v_start = (v_size - v_span)
              v_finish = v_size
            } else {
              if ((((v_range_index - v_request) % 11) == 0)) {
                v_finish = v_size
              }
            }
            if ((v_start >= v_size)) {
              advance2 = false
            }
            if (advance2) {
              if ((v_start < 0)) {
                v_start = 0
              }
              if ((v_finish > v_size)) {
                v_finish = v_size
              }
              var v_slot = v_valid
              locally {
                while (((v_slot > 0) && (v_begin_at((v_slot - 1)) > v_start))) {
                  v_begin_at(v_slot) = v_begin_at((v_slot - 1))
                  v_end_at(v_slot) = v_end_at((v_slot - 1))
                  v_slot -= 1
                }
              }
              v_begin_at(v_slot) = v_start
              v_end_at(v_slot) = v_finish
              v_valid += 1
            }
            v_range_index += 1
          }
        }
        var v_index = 0
        locally {
          while ((v_index < v_valid)) {
            var v_from = v_begin_at(v_index)
            var v_to = v_end_at(v_index)
            v_index += 1
            locally {
              while (((v_index < v_valid) && (v_begin_at(v_index) <= v_to))) {
                if ((v_end_at(v_index) > v_to)) {
                  v_to = v_end_at(v_index)
                }
                v_index += 1
              }
            }
            v_digest = ((((v_digest * 31) + (3 * v_from)) + (7 * (v_to - v_from))) % 16777213)
          }
        }
        v_digest = ((((v_digest * 31) + v_size) + v_valid) % 16777213)
        v_request += 1
      }
    }
    return v_digest
  }
}

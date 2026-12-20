import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_occupied = new Array[Int](640)
  private val v_origins = new Array[Int](71)
  private val v_lengths = new Array[Int](71)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_volume = 0
      while ((v_volume < 31)) {
        locally {
          var v_i = 0
          while ((v_i < 640)) {
            v_occupied(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_handle = 0
          while ((v_handle < 71)) {
            v_lengths(v_handle) = 0
            v_handle += 1
          }
        }
        locally {
          var v_event = 0
          while ((v_event < 1196)) {
            var advance4 = true
            var v_handle = ((((v_event * 19) + ((v_event / 71) * 17)) + (v_volume * 11)) % 71)
            locally {
              var v_sector = v_origins(v_handle)
              while ((v_sector < (v_origins(v_handle) + v_lengths(v_handle)))) {
                v_occupied(v_sector) = 0
                v_sector += 1
              }
            }
            v_lengths(v_handle) = 0
            if ((((v_event + (v_volume * 7)) % 11) < 3)) {
              v_digest = ((((v_digest * 31) + v_handle) + 1) % 16777213)
              advance4 = false
            }
            if (advance4) {
              var v_span = (2 + ((((v_event * 31) + (v_volume * 19)) + ((v_event / 59) * 7)) % 33))
              var v_free = 0
              var v_start = (-1)
              locally {
                var v_sector = 0
                var running6 = true
                while (running6 && (v_sector < 640)) {
                  if ((v_occupied(v_sector) == 0)) {
                    v_free += 1
                    if ((v_free == v_span)) {
                      v_start = ((v_sector - v_span) + 1)
                      running6 = false
                    }
                  } else {
                    v_free = 0
                  }
                  if (running6) {
                    v_sector += 1
                  }
                }
              }
              if ((v_start >= 0)) {
                v_origins(v_handle) = v_start
                v_lengths(v_handle) = v_span
                locally {
                  var v_sector = v_start
                  while ((v_sector < (v_start + v_span))) {
                    v_occupied(v_sector) = 1
                    v_sector += 1
                  }
                }
              }
              v_digest = (((((v_digest * 31) + (7 * (v_start + 1))) + (13 * v_span)) + v_handle) % 16777213)
            }
            v_event += 1
          }
        }
        v_volume += 1
      }
    }
    return v_digest
  }
}

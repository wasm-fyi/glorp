import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_page = new Array[Int](8192)
  private val v_offset = new Array[Int](143)
  private val v_length = new Array[Int](143)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_transaction = 0
      while ((v_transaction < 107)) {
        var v_cursor = 0
        locally {
          var v_slot = 0
          while ((v_slot < 143)) {
            var v_bytes = (8 + ((((37 * v_slot) + (13 * v_transaction)) + (v_slot / 11)) % 47))
            v_offset(v_slot) = v_cursor
            v_length(v_slot) = v_bytes
            locally {
              var v_i = 0
              while ((v_i < v_bytes)) {
                v_page(v_cursor) = (((((17 * v_slot) + (29 * v_i)) + (59 * v_transaction)) + (v_i * v_slot)) % 251)
                v_cursor += 1
                v_i += 1
              }
            }
            v_slot += 1
          }
        }
        locally {
          var v_slot = 0
          while ((v_slot < 143)) {
            if ((((((v_slot * 37) + (v_transaction * 11)) + (v_slot / 7)) % 59) < 17)) {
              v_length(v_slot) = 0
            }
            v_slot += 1
          }
        }
        var v_next = 0
        locally {
          var v_slot = 0
          while ((v_slot < 143)) {
            var advance5 = true
            var v_bytes = v_length(v_slot)
            if ((v_bytes == 0)) {
              advance5 = false
            }
            if (advance5) {
              var v_from = v_offset(v_slot)
              locally {
                var v_i = 0
                while ((v_i < v_bytes)) {
                  v_page((v_next + v_i)) = v_page((v_from + v_i))
                  v_i += 1
                }
              }
              v_offset(v_slot) = v_next
              v_next += v_bytes
            }
            v_slot += 1
          }
        }
        locally {
          var v_slot = 0
          while ((v_slot < 143)) {
            if ((v_length(v_slot) > 0)) {
              v_digest = (((((31 * v_digest) + v_slot) + (11 * v_offset(v_slot))) + v_length(v_slot)) % 16777213)
            }
            v_slot += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < v_next)) {
            v_digest = ((((31 * v_digest) + v_page(v_i)) + (v_i % 97)) % 16777213)
            v_i += 1
          }
        }
        v_transaction += 1
      }
    }
    return v_digest
  }
}

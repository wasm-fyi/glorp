import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_phase = new Array[Int](9)
  private val v_times = new Array[Int](9)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_node = 0
      while ((v_node < 9)) {
        v_phase(v_node) = (4030 + (4 * v_node))
        v_times(v_node) = 0
        v_node += 1
      }
    }
    locally {
      var v_epoch = 1
      while ((v_epoch < 733)) {
        var v_elapsed = (v_epoch * 83)
        locally {
          var v_node = 0
          while ((v_node < 9)) {
            var advance3 = true
            if (((((v_epoch * 7) + (v_node * 3)) % 29) < 4)) {
              advance3 = false
            }
            if (advance3) {
              var v_offset = ((4030 + (v_node * 4)) + ((v_elapsed * (997 + (2 * v_node))) / 1000))
              var v_jitter = ((((v_epoch * 13) + (v_node * 7)) % 9) - 4)
              var v_reported = ((v_offset + v_jitter) % 4096)
              var v_last = v_phase(v_node)
              var v_expected_ticks = (v_elapsed - v_times(v_node))
              var v_prediction = (v_last + v_expected_ticks)
              var v_delta = ((((v_reported - (v_prediction % 4096)) + 6144) % 4096) - 2048)
              var v_current = (v_prediction + v_delta)
              v_phase(v_node) = v_current
              v_times(v_node) = v_elapsed
              var v_signal = ((((v_current - v_last) * 17) + (37 * v_delta)) + 911)
              v_digest = ((((v_digest * 31) + v_signal) + v_node) % 16777213)
            }
            v_node += 1
          }
        }
        v_epoch += 1
      }
    }
    return v_digest
  }
}

import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_readings = new Array[Int](1536)

  private def p_gray(v_index: Int): Int = {
    var v_value = (v_index % 4)
    return (if ((v_value < 2)) v_value else (5 - v_value))
  }

  private def p_phase(v_state: Int): Int = {
    return (if ((v_state < 2)) v_state else (5 - v_state))
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_position = 4096
    locally {
      var v_tick = 0
      while ((v_tick < 1536)) {
        if (((v_tick % 93) < 49)) {
          v_position += 1
        } else {
          v_position -= 1
        }
        var v_observed = v_position
        if (((v_tick % 43) == 11)) {
          v_observed -= 1
        } else {
          if (((v_tick % 107) == 29)) {
            v_observed += 1
          }
        }
        v_readings(v_tick) = p_gray(v_observed)
        v_tick += 1
      }
    }
    var v_previous = 0
    var v_count = 4096
    var v_invalid = 0
    var v_digest = 17
    locally {
      var v_tick = 0
      while ((v_tick < 1536)) {
        var v_next = p_phase(v_readings(v_tick))
        var v_difference = (((v_next - v_previous) + 4) % 4)
        if ((v_difference == 1)) {
          v_count += 1
        } else {
          if ((v_difference == 3)) {
            v_count -= 1
          } else {
            if ((v_difference == 2)) {
              v_invalid += 1
            }
          }
        }
        if (((v_tick % 13) == 0)) {
          v_digest = ((((v_digest * 31) + v_count) + (v_invalid * 3)) % 16777213)
        }
        v_previous = v_next
        v_tick += 1
      }
    }
    return ((((v_digest * 31) + v_count) + (v_invalid * 7)) % 16777213)
  }
}

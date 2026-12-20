import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_left = new Array[Int](1688)
  private val v_right = new Array[Int](1688)
  private val v_maximum = new Array[Int](1688)
  private val v_queue = new Array[Int](1688)
  private val v_gains = new Array[Int](1664)

  private def p_magnitude(v_value: Int): Int = {
    return (if ((v_value < 0)) (-v_value) else v_value)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_take = 0
      while ((v_take < 31)) {
        locally {
          var v_i = 0
          while ((v_i < 1688)) {
            var v_mid = (29 * (((((17 * v_i) + (61 * (v_i / 43))) + (v_take * 31)) % 1103) - 551))
            var v_side = (23 * ((((7 * v_i) + (v_take * 19)) % 419) - 209))
            var v_transientValue = (if ((((v_i + (17 * v_take)) % 97) < 3)) 9130 else 0)
            v_left(v_i) = ((v_mid + v_side) + v_transientValue)
            v_right(v_i) = ((v_mid - v_side) + (v_transientValue / 2))
            v_maximum(v_i) = (if ((p_magnitude(v_left(v_i)) > p_magnitude(v_right(v_i)))) p_magnitude(v_left(v_i)) else p_magnitude(v_right(v_i)))
            v_i += 1
          }
        }
        var v_head = 0
        var v_tail = 0
        var v_gain = 4096
        locally {
          var v_i = 0
          while ((v_i < 1687)) {
            locally {
              while (((v_tail > v_head) && (v_maximum(v_queue((v_tail - 1))) <= v_maximum(v_i)))) {
                v_tail -= 1
              }
            }
            v_queue(v_tail) = v_i
            v_tail += 1
            if ((v_queue(v_head) < (v_i - 23))) {
              v_head += 1
            }
            if ((v_i >= 23)) {
              var v_peak = v_maximum(v_queue(v_head))
              var v_desired = (if ((v_peak > 15800)) (64716800 / v_peak) else 4096)
              if ((v_desired < v_gain)) {
                v_gain = v_desired
              } else {
                v_gain += (((v_desired - v_gain) + 21) / 22)
              }
              v_gains((v_i - 23)) = v_gain
            }
            v_i += 1
          }
        }
        locally {
          var v_i = 0
          while ((v_i < 1664)) {
            var v_l = ((v_left(v_i) * v_gains(v_i)) / 4096)
            var v_r = ((v_right(v_i) * v_gains(v_i)) / 4096)
            v_digest = ((((((31 * v_digest) + v_l) + (3 * v_r)) + v_gains(v_i)) + 64000) % 16777213)
            v_i += 1
          }
        }
        v_take += 1
      }
    }
    return v_digest
  }
}

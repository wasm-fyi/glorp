import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_waiting = new Array[Int](288)
  private val v_release = new Array[Int](288)
  private val v_stop = new Array[Int](384)
  private val v_travel = new Array[Int](384)
  private val v_riders = new Array[Int](384)
  private val v_revenue = new Array[Int](384)

  private def p_lesser(v_first: Int, v_second: Int): Int = {
    return (if ((v_first < v_second)) v_first else v_second)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    locally {
      var v_station = 0
      while ((v_station < 288)) {
        v_waiting(v_station) = 0
        v_release(v_station) = 0
        v_station += 1
      }
    }
    locally {
      var v_train = 0
      while ((v_train < 384)) {
        v_stop(v_train) = ((v_train / 12) % 24)
        v_travel(v_train) = ((7 * v_train) % 19)
        v_riders(v_train) = (v_train % 43)
        v_revenue(v_train) = 0
        v_train += 1
      }
    }
    var v_checksum = 17
    locally {
      var v_tick = 0
      while ((v_tick < 72)) {
        var v_phase = 17
        locally {
          var v_station = 0
          while ((v_station < 288)) {
            v_waiting(v_station) += ((((17 * v_station) + (31 * v_tick)) + (13 * (v_tick / 7))) % 19)
            v_station += 1
          }
        }
        locally {
          var v_train = 0
          while ((v_train < 384)) {
            var v_line = (v_train % 12)
            var v_station = ((24 * v_line) + v_stop(v_train))
            var v_capacity = (43 + (v_train % 35))
            if ((v_travel(v_train) > 0)) {
              v_travel(v_train) -= 1
            } else {
              if ((v_tick >= v_release(v_station))) {
                var v_alighting = p_lesser(v_riders(v_train), ((((11 * v_tick) + (17 * v_stop(v_train))) + v_riders(v_train)) % 21))
                v_riders(v_train) -= v_alighting
                var v_boarding = p_lesser((v_capacity - v_riders(v_train)), v_waiting(v_station))
                v_riders(v_train) += v_boarding
                v_revenue(v_train) += (v_boarding * (2 + (v_line % 4)))
                v_waiting(v_station) -= v_boarding
                v_release(v_station) = ((v_tick + 1) + (v_boarding / 17))
                v_travel(v_train) = ((2 + (((19 * v_station) + v_line) % 9)) + (v_boarding / 12))
                v_stop(v_train) = ((v_stop(v_train) + 1) % 24)
              }
            }
            v_phase = ((((((31 * v_phase) + (7 * v_riders(v_train))) + v_revenue(v_train)) + (13 * v_stop(v_train))) + v_travel(v_train)) % 16777213)
            v_train += 1
          }
        }
        locally {
          var v_station = 0
          while ((v_station < 288)) {
            v_phase = (((31 * v_phase) + v_waiting(v_station)) % 16777213)
            v_station += 1
          }
        }
        v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        v_tick += 1
      }
    }
    return v_checksum
  }
}

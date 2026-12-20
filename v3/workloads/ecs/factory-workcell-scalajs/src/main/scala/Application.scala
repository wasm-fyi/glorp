import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_heat = new Array[Int](1024)
  private val v_remaining = new Array[Int](1024)
  private val v_defects = new Array[Int](1024)
  private val v_completed = new Array[Int](1024)
  private val v_queued = new Array[Int](64)

  private def p_lesser(v_first: Int, v_second: Int): Int = {
    return (if ((v_first < v_second)) v_first else v_second)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    locally {
      var v_queue = 0
      while ((v_queue < 64)) {
        v_queued(v_queue) = 0
        v_queue += 1
      }
    }
    locally {
      var v_cell = 0
      while ((v_cell < 1024)) {
        v_heat(v_cell) = (v_cell % 31)
        v_remaining(v_cell) = (v_cell % 53)
        v_completed(v_cell) = 0
        v_defects(v_cell) = 0
        v_cell += 1
      }
    }
    var v_checksum = 17
    locally {
      var v_tick = 0
      while ((v_tick < 72)) {
        locally {
          var v_queue = 0
          while ((v_queue < 64)) {
            v_queued(v_queue) += (((31 * v_queue) + (17 * v_tick)) % 109)
            v_queue += 1
          }
        }
        var v_phase = 17
        locally {
          var v_cell = 0
          while ((v_cell < 1024)) {
            var v_queue = (v_cell % 64)
            if ((v_heat(v_cell) >= 90)) {
              v_heat(v_cell) -= 18
            } else {
              if ((v_remaining(v_cell) == 0)) {
                v_remaining(v_cell) = p_lesser(v_queued(v_queue), (12 + (((17 * v_queue) + v_tick) % 31)))
                v_queued(v_queue) -= v_remaining(v_cell)
              }
              var v_produced = p_lesser(v_remaining(v_cell), (1 + ((7 * v_cell) % 13)))
              v_remaining(v_cell) -= v_produced
              if ((v_produced > 0)) {
                v_heat(v_cell) += (v_produced + 2)
                var v_faults = ((((3 * v_heat(v_cell)) + (11 * v_tick)) + v_queue) % (v_produced + 1))
                if ((v_heat(v_cell) < 50)) {
                  v_faults /= 4
                }
                v_defects(v_cell) += v_faults
                v_completed(v_cell) += (v_produced - v_faults)
                v_queued(((v_queue + 17) % 64)) += v_faults
              } else {
                v_heat(v_cell) /= 2
              }
            }
            v_phase = ((((((31 * v_phase) + v_remaining(v_cell)) + (3 * v_completed(v_cell))) + (11 * v_defects(v_cell))) + (7 * v_heat(v_cell))) % 16777213)
            v_cell += 1
          }
        }
        locally {
          var v_queue = 0
          while ((v_queue < 64)) {
            v_phase = (((31 * v_phase) + v_queued(v_queue)) % 16777213)
            v_queue += 1
          }
        }
        v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        v_tick += 1
      }
    }
    return v_checksum
  }
}

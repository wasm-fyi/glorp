import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_temperature = new Array[Int](1344)
  private val v_quantity = new Array[Int](1344)
  private val v_age = new Array[Int](1344)
  private val v_spoiled = new Array[Int](1344)
  private val v_shipped = new Array[Int](1344)
  private val v_budget = new Array[Int](24)

  private def p_lesser(v_first: Int, v_second: Int): Int = {
    return (if ((v_first < v_second)) v_first else v_second)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    locally {
      var v_room = 0
      while ((v_room < 1344)) {
        v_temperature(v_room) = (10 + ((11 * v_room) % 21))
        v_quantity(v_room) = (30 + ((19 * v_room) % 65))
        v_age(v_room) = (v_room % 7)
        v_spoiled(v_room) = 0
        v_shipped(v_room) = 0
        v_room += 1
      }
    }
    var v_checksum = 17
    locally {
      var v_tick = 0
      while ((v_tick < 72)) {
        locally {
          var v_depot = 0
          while ((v_depot < 24)) {
            v_budget(v_depot) = (130 + (((37 * v_depot) + (29 * v_tick)) % 613))
            v_depot += 1
          }
        }
        var v_digest = (17 + v_tick)
        locally {
          var v_room = 0
          while ((v_room < 1344)) {
            var v_depot = (v_room % 24)
            var v_desired = (11 + (v_room % 13))
            v_temperature(v_room) += (((((17 * v_depot) + (11 * v_tick)) + v_quantity(v_room)) % 15) + (v_quantity(v_room) / 24))
            var v_need = (if ((v_temperature(v_room) > v_desired)) (v_temperature(v_room) - v_desired) else 0)
            var v_cooling = p_lesser(v_need, p_lesser(17, v_budget(v_depot)))
            v_budget(v_depot) -= v_cooling
            v_temperature(v_room) -= v_cooling
            v_age(v_room) += 1
            if (((v_temperature(v_room) > 30) && (v_age(v_room) > 4))) {
              var v_waste = p_lesser((1 + ((v_temperature(v_room) - 28) / 2)), v_quantity(v_room))
              v_quantity(v_room) -= v_waste
              v_spoiled(v_room) += v_waste
            }
            if ((((v_depot + v_age(v_room)) % 7) == 0)) {
              var v_outbound = p_lesser((((7 * v_tick) + (11 * v_depot)) % 29), v_quantity(v_room))
              v_quantity(v_room) -= v_outbound
              v_shipped(v_room) += v_outbound
            }
            if ((v_quantity(v_room) < 12)) {
              v_quantity(v_room) = (30 + (((13 * v_depot) + (17 * v_tick)) % 65))
              v_age(v_room) = 0
            }
            var v_result = ((((v_temperature(v_room) + (3 * v_quantity(v_room))) + (7 * v_spoiled(v_room))) + (13 * v_shipped(v_room))) + v_cooling)
            v_digest = (((31 * v_digest) + v_result) % 16777213)
            v_room += 1
          }
        }
        locally {
          var v_depot = 0
          while ((v_depot < 24)) {
            v_digest = (((31 * v_digest) + v_budget(v_depot)) % 16777213)
            v_depot += 1
          }
        }
        v_checksum = (((31 * v_checksum) + v_digest) % 16777213)
        v_tick += 1
      }
    }
    return v_checksum
  }
}

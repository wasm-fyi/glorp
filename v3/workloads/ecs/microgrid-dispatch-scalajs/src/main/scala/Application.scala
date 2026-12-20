import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_energy = new Array[Int](3072)
  private val v_outages = new Array[Int](3072)
  private val v_delivered = new Array[Int](3072)

  private def p_lesser(v_first: Int, v_second: Int): Int = {
    return (if ((v_first < v_second)) v_first else v_second)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    locally {
      var v_site = 0
      while ((v_site < 3072)) {
        v_energy(v_site) = ((7 * v_site) % 49)
        v_outages(v_site) = 0
        v_delivered(v_site) = 0
        v_site += 1
      }
    }
    var v_checksum = 17
    locally {
      var v_tick = 0
      while ((v_tick < 72)) {
        locally {
          var v_bus = 0
          while ((v_bus < 32)) {
            var v_cloud = ((((7 * v_bus) + (29 * v_tick)) + (3 * (v_tick / 9))) % 73)
            var v_available = 0
            locally {
              var v_connection = 0
              while ((v_connection < 96)) {
                var v_site = (v_bus + (32 * v_connection))
                var v_exposure = ((100 - v_cloud) - ((17 * v_site) % 32))
                if ((v_exposure > 0)) {
                  v_available += ((((13 * v_site) % 61) * v_exposure) / 100)
                }
                if ((v_cloud > 50)) {
                  var v_discharge = p_lesser((3 + (v_site % 11)), v_energy(v_site))
                  v_energy(v_site) -= v_discharge
                  v_available += v_discharge
                }
                v_connection += 1
              }
            }
            locally {
              var v_priority = 0
              while ((v_priority < 2)) {
                locally {
                  var v_connection = 0
                  while ((v_connection < 96)) {
                    var v_site = (v_bus + (32 * v_connection))
                    var v_essential = (if ((((v_site / 32) % 3) == 0)) 0 else 1)
                    if ((v_essential == v_priority)) {
                      var v_demand = ((2 + ((7 * v_site) % 31)) + (((7 * v_tick) + v_bus) % 12))
                      v_delivered(v_site) = p_lesser(v_demand, v_available)
                      if ((v_delivered(v_site) < v_demand)) {
                        v_outages(v_site) += 1
                      }
                      v_available -= v_delivered(v_site)
                    }
                    v_connection += 1
                  }
                }
                v_priority += 1
              }
            }
            locally {
              var v_connection = 0
              while ((v_connection < 96)) {
                var v_site = (v_bus + (32 * v_connection))
                var v_storage = ((49 + (v_site % 43)) - v_energy(v_site))
                var v_charge = p_lesser(v_storage, p_lesser((3 + (v_site % 11)), v_available))
                v_energy(v_site) += v_charge
                v_available -= v_charge
                v_connection += 1
              }
            }
            v_bus += 1
          }
        }
        var v_phase = (17 + v_tick)
        locally {
          var v_site = 0
          while ((v_site < 3072)) {
            v_phase = (((((31 * v_phase) + (13 * v_energy(v_site))) + (17 * v_outages(v_site))) + (7 * v_delivered(v_site))) % 16777213)
            v_site += 1
          }
        }
        v_checksum = (((31 * v_checksum) + v_phase) % 16777213)
        v_tick += 1
      }
    }
    return v_checksum
  }
}

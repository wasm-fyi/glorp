import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_state = new Array[Int](640)
  private val v_conductance = new Array[Int](641)
  private val v_factor = new Array[Int](640)
  private val v_solution = new Array[Int](640)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_experiment = 0
      while ((v_experiment < 34)) {
        locally {
          var v_segment = 0
          while ((v_segment < 640)) {
            v_state(v_segment) = (2000 + ((((37 * v_segment) + (23 * v_experiment)) + ((v_segment / 11) * 53)) % 331))
            v_segment += 1
          }
        }
        locally {
          var v_interfaceIndex = 0
          while ((v_interfaceIndex <= 640)) {
            v_conductance(v_interfaceIndex) = (12 + ((((7 * v_interfaceIndex) + (61 * v_experiment)) + ((v_interfaceIndex / 31) * 19)) % 57))
            v_interfaceIndex += 1
          }
        }
        locally {
          var v_x = 0
          while ((v_x < 640)) {
            var v_lower = v_conductance(v_x)
            var v_upper = v_conductance((v_x + 1))
            var v_denominator = ((256 + v_lower) + v_upper)
            if ((v_x > 0)) {
              v_denominator -= ((v_lower * v_factor((v_x - 1))) / 4096)
            }
            v_factor(v_x) = ((v_upper * 4096) / v_denominator)
            v_x += 1
          }
        }
        locally {
          var v_step = 0
          while ((v_step < 76)) {
            var v_inlet = (1997 + (((17 * v_step) + (71 * v_experiment)) % 493))
            var v_outlet = (1884 + (((11 * v_step) + (19 * v_experiment)) % 421))
            locally {
              var v_x = 0
              while ((v_x < 640)) {
                var v_lower = v_conductance(v_x)
                var v_upper = v_conductance((v_x + 1))
                var v_denominator = ((256 + v_lower) + v_upper)
                var v_rhs = (256 * v_state(v_x))
                if (((((v_x + (29 * v_step)) + (31 * v_experiment)) % 79) < 17)) {
                  v_rhs += (((v_x % 31) + 23) * ((v_step % 11) + 4))
                }
                if ((v_x == 0)) {
                  v_rhs += (v_lower * v_inlet)
                } else {
                  v_denominator -= ((v_lower * v_factor((v_x - 1))) / 4096)
                  v_rhs += (v_lower * v_solution((v_x - 1)))
                }
                if ((v_x == 639)) {
                  v_rhs += (v_upper * v_outlet)
                }
                v_solution(v_x) = (v_rhs / v_denominator)
                v_x += 1
              }
            }
            var v_downstream = 0
            locally {
              var v_x = 639
              while ((v_x >= 0)) {
                if ((v_x != 639)) {
                  v_downstream = (v_solution(v_x) + ((v_factor(v_x) * v_downstream) / 4096))
                } else {
                  v_downstream = v_solution(v_x)
                }
                v_state(v_x) = v_downstream
                v_x -= 1
              }
            }
            locally {
              var v_x = 0
              while ((v_x < 640)) {
                v_digest = ((((31 * v_digest) + v_state(v_x)) + (7 * v_x)) % 16777213)
                v_x += 9
              }
            }
            v_step += 1
          }
        }
        v_experiment += 1
      }
    }
    return v_digest
  }
}

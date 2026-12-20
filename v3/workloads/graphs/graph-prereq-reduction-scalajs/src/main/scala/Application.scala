import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_direct = new Array[Int](1024)
  private val v_closure = new Array[Int](1024)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_plan = 0
      while ((v_plan < 371)) {
        locally {
          var v_source = 0
          while ((v_source < 32)) {
            locally {
              var v_target = 0
              while ((v_target < 32)) {
                var v_relationship = ((v_target > v_source) && ((((((v_source * 13) + (v_target * 19)) + (v_plan * 41)) + (v_source * v_target)) % 83) < (8 + (v_plan % 23))))
                v_direct(((v_source * 32) + v_target)) = (if (v_relationship) 1 else 0)
                v_closure(((v_source * 32) + v_target)) = v_direct(((v_source * 32) + v_target))
                v_target += 1
              }
            }
            v_source += 1
          }
        }
        locally {
          var v_update = 30
          while ((v_update >= 0)) {
            locally {
              var v_child = (v_update + 1)
              while ((v_child < 32)) {
                if ((v_direct(((v_update * 32) + v_child)) != 0)) {
                  locally {
                    var v_descendant = (v_child + 1)
                    while ((v_descendant < 32)) {
                      if ((v_closure(((v_child * 32) + v_descendant)) != 0)) {
                        v_closure(((v_update * 32) + v_descendant)) = 1
                      }
                      v_descendant += 1
                    }
                  }
                }
                v_child += 1
              }
            }
            v_update -= 1
          }
        }
        locally {
          var v_step = 0
          while ((v_step < 32)) {
            locally {
              var v_dependency = (v_step + 1)
              while ((v_dependency < 32)) {
                var advance8 = true
                if ((v_direct(((v_step * 32) + v_dependency)) == 0)) {
                  advance8 = false
                }
                if (advance8) {
                  var v_covered = false
                  locally {
                    var v_child = (v_step + 1)
                    var running9 = true
                    while (running9 && (v_child < v_dependency)) {
                      if (((v_direct(((v_step * 32) + v_child)) != 0) && (v_closure(((v_child * 32) + v_dependency)) != 0))) {
                        v_covered = true
                        running9 = false
                      }
                      if (running9) {
                        v_child += 1
                      }
                    }
                  }
                  if ((!v_covered)) {
                    v_digest = ((((v_digest * 31) + (11 * v_step)) + (17 * v_dependency)) % 16777213)
                  }
                }
                v_dependency += 1
              }
            }
            v_step += 1
          }
        }
        v_plan += 1
      }
    }
    return v_digest
  }
}

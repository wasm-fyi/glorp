import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_generation = new Array[Int](4096)
  private val v_dirty = new Array[Int](1365)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_scene = 0
      while ((v_scene < 29)) {
        locally {
          var v_i = 0
          while ((v_i < 4096)) {
            v_generation(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_frame = 1
          while ((v_frame < 87)) {
            locally {
              var v_change = 0
              while ((v_change < 42)) {
                var advance4 = true
                var v_x = ((((v_change * 71) + (v_frame * 17)) + (v_scene * 31)) % 64)
                var v_y = ((((v_change * 11) + (v_frame * 41)) + (v_scene * 23)) % 64)
                if ((v_generation(((v_y * 64) + v_x)) == v_frame)) {
                  advance4 = false
                }
                if (advance4) {
                  v_generation(((v_y * 64) + v_x)) = v_frame
                  var v_side = 32
                  var v_base = 0
                  var v_row = (v_y / 2)
                  var v_col = (v_x / 2)
                  locally {
                    while ((v_side > 0)) {
                      v_dirty(((v_base + (v_row * v_side)) + v_col)) = (v_frame + (v_scene * 87))
                      v_base += (v_side * v_side)
                      v_side /= 2
                      v_row /= 2
                      v_col /= 2
                    }
                  }
                }
                v_change += 1
              }
            }
            var v_total = 0
            locally {
              var v_i = 0
              while ((v_i < 1365)) {
                if ((v_dirty(v_i) == (v_frame + (v_scene * 87)))) {
                  v_total += (1 + (v_i % 31))
                }
                v_i += 1
              }
            }
            v_digest = ((((v_digest * 31) + (13 * v_total)) + v_frame) % 16777213)
            v_frame += 1
          }
        }
        v_scene += 1
      }
    }
    return v_digest
  }
}

import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_tile = new Array[Int](1536)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_view = 0
      while ((v_view < 37)) {
        locally {
          var v_pixel = 0
          while ((v_pixel < 1536)) {
            v_tile(v_pixel) = (19 + (((((v_pixel % 48) * 3) + ((v_pixel / 48) * 11)) + v_view) % 43))
            v_pixel += 1
          }
        }
        locally {
          var v_layer = 0
          while ((v_layer < 6)) {
            var v_left = ((((v_view * 13) + (v_layer * 5)) % 44) - 7)
            var v_top = ((((v_view * 5) + (v_layer * 11)) % 36) - 9)
            var v_width = (10 + ((v_view + (v_layer * 9)) % 21))
            var v_height = (8 + (((v_view * 7) + (v_layer * 3)) % 18))
            locally {
              var v_y = 0
              while ((v_y < 32)) {
                var advance4 = true
                if (((v_y < v_top) || (v_y >= (v_top + v_height)))) {
                  advance4 = false
                }
                if (advance4) {
                  locally {
                    var v_x = 0
                    while ((v_x < 48)) {
                      var advance5 = true
                      if (((v_x < v_left) || (v_x >= (v_left + v_width)))) {
                        advance5 = false
                      }
                      if (advance5) {
                        var v_distance = (((v_x - v_left) * 11) + ((v_y - v_top) * 29))
                        var v_alpha = (48 + ((v_distance + (v_layer * 19)) % 172))
                        var v_luma = (61 + (((v_layer * 41) + (v_distance * 3)) % 195))
                        var v_pixel = ((v_y * 48) + v_x)
                        v_tile(v_pixel) = ((((v_alpha * v_luma) + ((255 - v_alpha) * v_tile(v_pixel))) + 127) / 255)
                      }
                      v_x += 1
                    }
                  }
                }
                v_y += 1
              }
            }
            v_layer += 1
          }
        }
        locally {
          var v_sample = 0
          while ((v_sample < 1536)) {
            v_digest = ((((v_digest * 31) + v_tile(v_sample)) + (v_sample % 67)) % 16777213)
            v_sample += 1
          }
        }
        v_view += 1
      }
    }
    return v_digest
  }
}

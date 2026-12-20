import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_pixels = new Array[Int](8960)
  private val v_filtered = new Array[Int](8960)
  private val v_image = new Array[Int](8960)
  private val v_samples = new Array[Int](126)
  private val v_prefix = new Array[Int](126)
  private val v_suffix = new Array[Int](126)

  private def p_select(v_a: Int, v_b: Int, v_open: Int): Int = {
    if ((v_open > 0)) {
      return (if ((v_a > v_b)) v_a else v_b)
    }
    return (if ((v_a < v_b)) v_a else v_b)
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_scene = 0
      while ((v_scene < 26)) {
        locally {
          var v_row = 0
          while ((v_row < 80)) {
            locally {
              var v_x = 0
              while ((v_x < 112)) {
                var v_gradient = ((((v_row * 7) + (v_x * 3)) + (((v_row / 17) * (v_x / 9)) * 11)) % 181)
                var v_speck = (if ((((((v_row * 43) + (v_x * 61)) + (17 * v_scene)) % 53) < 7)) 61 else 0)
                v_pixels(((v_row * 112) + v_x)) = ((v_gradient + v_speck) + ((((13 * v_scene) + v_row) + v_x) % 13))
                v_x += 1
              }
            }
            v_row += 1
          }
        }
        var v_radius = (2 + (v_scene % 6))
        var v_width = ((2 * v_radius) + 1)
        locally {
          var v_pass = 0
          while ((v_pass < 4)) {
            var v_open = (v_pass / 2)
            var v_horizontal = (if (((v_pass % 2) == 0)) 1 else 0)
            var v_lines = (if ((v_horizontal == 1)) 80 else 112)
            var v_length = (if ((v_horizontal == 1)) 112 else 80)
            var v_stride = (if ((v_horizontal == 1)) 1 else 112)
            var v_padded = (v_length + (2 * v_radius))
            locally {
              var v_line = 0
              while ((v_line < v_lines)) {
                var v_start = (if ((v_horizontal == 1)) (v_line * 112) else v_line)
                locally {
                  var v_i = 0
                  while ((v_i < v_padded)) {
                    var v_position = (v_i - v_radius)
                    if ((v_position < 0)) {
                      v_position = 0
                    }
                    if ((v_position >= v_length)) {
                      v_position = (v_length - 1)
                    }
                    var v_path = (v_start + (v_position * v_stride))
                    if ((v_pass == 0)) {
                      v_samples(v_i) = v_pixels(v_path)
                    } else {
                      if ((v_horizontal == 1)) {
                        v_samples(v_i) = v_image(v_path)
                      } else {
                        v_samples(v_i) = v_filtered(v_path)
                      }
                    }
                    v_prefix(v_i) = (if (((v_i % v_width) == 0)) v_samples(v_i) else p_select(v_prefix((v_i - 1)), v_samples(v_i), v_open))
                    v_i += 1
                  }
                }
                locally {
                  var v_i = (v_padded - 1)
                  while ((v_i >= 0)) {
                    v_suffix(v_i) = (if (((((v_i + 1) % v_width) == 0) || (v_i == (v_padded - 1)))) v_samples(v_i) else p_select(v_suffix((v_i + 1)), v_samples(v_i), v_open))
                    v_i -= 1
                  }
                }
                locally {
                  var v_i = 0
                  while ((v_i < v_length)) {
                    var v_result = p_select(v_suffix(v_i), v_prefix(((v_i + v_width) - 1)), v_open)
                    var v_path = (v_start + (v_i * v_stride))
                    if ((v_horizontal == 1)) {
                      v_filtered(v_path) = v_result
                    } else {
                      v_image(v_path) = v_result
                    }
                    v_i += 1
                  }
                }
                v_line += 1
              }
            }
            v_pass += 1
          }
        }
        locally {
          var v_p = 0
          while ((v_p < 8960)) {
            var v_spot = (v_pixels(v_p) - v_image(v_p))
            v_digest = ((((31 * v_digest) + (11 * v_spot)) + (v_p % 31)) % 16777213)
            v_p += 1
          }
        }
        v_scene += 1
      }
    }
    return v_digest
  }
}

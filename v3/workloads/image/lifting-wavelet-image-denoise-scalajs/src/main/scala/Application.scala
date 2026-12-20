import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_original = new Array[Int](3072)
  private val v_pixels = new Array[Int](3072)
  private val v_even = new Array[Int](32)
  private val v_odd = new Array[Int](32)

  private def p_floorDivision(v_a: Int, v_b: Int): Int = {
    return (if ((v_a >= 0)) (v_a / v_b) else (((v_a - v_b) + 1) / v_b))
  }

  private def p_forward(v_base: Int, v_stride: Int, v_size: Int): Unit = {
    var v_half = (v_size / 2)
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        v_even(v_i) = v_pixels((v_base + ((2 * v_i) * v_stride)))
        v_odd(v_i) = v_pixels((v_base + (((2 * v_i) + 1) * v_stride)))
        v_i += 1
      }
    }
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        var v_right = (if ((v_i < (v_half - 1))) v_even((v_i + 1)) else v_even(v_i))
        v_odd(v_i) -= p_floorDivision((v_even(v_i) + v_right), 2)
        v_i += 1
      }
    }
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        var v_left = (if ((v_i > 0)) v_odd((v_i - 1)) else v_odd(v_i))
        v_pixels((v_base + (v_i * v_stride))) = (v_even(v_i) + p_floorDivision(((v_left + v_odd(v_i)) + 2), 4))
        v_pixels((v_base + ((v_i + v_half) * v_stride))) = v_odd(v_i)
        v_i += 1
      }
    }
    ()
  }

  private def p_inverse(v_base: Int, v_stride: Int, v_size: Int): Unit = {
    var v_half = (v_size / 2)
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        v_odd(v_i) = v_pixels((v_base + ((v_i + v_half) * v_stride)))
        v_i += 1
      }
    }
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        var v_left = (if ((v_i > 0)) v_odd((v_i - 1)) else v_odd(v_i))
        v_even(v_i) = (v_pixels((v_base + (v_i * v_stride))) - p_floorDivision(((v_left + v_odd(v_i)) + 2), 4))
        v_i += 1
      }
    }
    locally {
      var v_i = 0
      while ((v_i < v_half)) {
        var v_right = (if ((v_i < (v_half - 1))) v_even((v_i + 1)) else v_even(v_i))
        v_pixels((v_base + ((2 * v_i) * v_stride))) = v_even(v_i)
        v_pixels((v_base + (((2 * v_i) + 1) * v_stride))) = (v_odd(v_i) + p_floorDivision((v_even(v_i) + v_right), 2))
        v_i += 1
      }
    }
    ()
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_capture = 0
      while ((v_capture < 37)) {
        locally {
          var v_row = 0
          while ((v_row < 48)) {
            locally {
              var v_col = 0
              while ((v_col < 64)) {
                var v_signal = (((((13 * (v_row / 6)) + (11 * (v_col / 13))) + ((v_row * v_col) / 19)) + (17 * v_capture)) % 211)
                var v_noise = (((((31 * v_row) + (53 * v_col)) + (97 * v_capture)) % 33) - 16)
                var v_pixel = ((v_row * 64) + v_col)
                v_original(v_pixel) = (v_signal + v_noise)
                v_pixels(v_pixel) = v_original(v_pixel)
                v_col += 1
              }
            }
            v_row += 1
          }
        }
        locally {
          var v_scale = 1
          while ((v_scale < 3)) {
            var v_width = (64 / v_scale)
            var v_height = (48 / v_scale)
            locally {
              var v_row = 0
              while ((v_row < v_height)) {
                p_forward((v_row * 64), 1, v_width)
                v_row += 1
              }
            }
            locally {
              var v_col = 0
              while ((v_col < v_width)) {
                p_forward(v_col, 64, v_height)
                v_col += 1
              }
            }
            v_scale += 1
          }
        }
        var v_threshold = (5 + (v_capture % 11))
        locally {
          var v_row = 0
          while ((v_row < 48)) {
            locally {
              var v_col = 0
              while ((v_col < 64)) {
                if (((v_row >= 12) || (v_col >= 16))) {
                  var v_offset = ((v_row * 64) + v_col)
                  var v_coefficient = v_pixels(v_offset)
                  if ((v_coefficient >= v_threshold)) {
                    v_pixels(v_offset) = (v_coefficient - v_threshold)
                  } else {
                    if ((v_coefficient <= (-v_threshold))) {
                      v_pixels(v_offset) = (v_coefficient + v_threshold)
                    } else {
                      v_pixels(v_offset) = 0
                    }
                  }
                }
                v_col += 1
              }
            }
            v_row += 1
          }
        }
        locally {
          var v_scale = 2
          while ((v_scale > 0)) {
            var v_width = (64 / v_scale)
            var v_height = (48 / v_scale)
            locally {
              var v_col = 0
              while ((v_col < v_width)) {
                p_inverse(v_col, 64, v_height)
                v_col += 1
              }
            }
            locally {
              var v_row = 0
              while ((v_row < v_height)) {
                p_inverse((v_row * 64), 1, v_width)
                v_row += 1
              }
            }
            v_scale -= 1
          }
        }
        locally {
          var v_pixel = 0
          while ((v_pixel < 3072)) {
            var v_delta = (v_pixels(v_pixel) - v_original(v_pixel))
            var v_error = (if ((v_delta < 0)) (-v_delta) else v_delta)
            v_digest = (((((31 * v_digest) + 256) + v_pixels(v_pixel)) + (7 * v_error)) % 16777213)
            v_pixel += 1
          }
        }
        v_capture += 1
      }
    }
    return v_digest
  }
}

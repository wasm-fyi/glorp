import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_readings = new Array[Int](49)
  private val v_votes = new Array[Int](401)
  private val v_intercepts = new Array[Int](49)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_unit = 0
      while ((v_unit < 119)) {
        locally {
          var v_index = 0
          while ((v_index < 401)) {
            v_votes(v_index) = 0
            v_index += 1
          }
        }
        locally {
          var v_reading = 0
          while ((v_reading < 49)) {
            var v_trim = (if (((((v_reading * 7) + v_unit) % 41) < 6)) (91 + (v_unit % 17)) else 0)
            v_readings(v_reading) = (((((71 + ((v_unit + 9) % 44)) + ((v_reading * (9 + (v_unit % 53))) / 8)) + (((v_reading * 31) + (v_unit * 19)) % 23)) - 11) + v_trim)
            v_reading += 1
          }
        }
        var v_population = 0
        locally {
          var v_left = 0
          while ((v_left < 49)) {
            locally {
              var v_right = (v_left + 1)
              while ((v_right < 49)) {
                var advance5 = true
                var v_distance = (v_right - v_left)
                if ((v_distance < 4)) {
                  advance5 = false
                }
                if (advance5) {
                  var v_slope = ((8 * (v_readings(v_right) - v_readings(v_left))) / v_distance)
                  var v_limited = (if ((v_slope < (-200))) (-200) else (if ((v_slope > 200)) 200 else v_slope))
                  v_votes((v_limited + 200)) += 1
                  v_population += 1
                }
                v_right += 1
              }
            }
            v_left += 1
          }
        }
        var v_median = ((v_population + 1) / 2)
        var v_rank = 0
        var v_fitted = 0
        locally {
          var v_slot = 0
          var running6 = true
          while (running6 && (v_slot < 401)) {
            v_rank += v_votes(v_slot)
            if ((v_rank >= v_median)) {
              v_fitted = (v_slot - 200)
              running6 = false
            }
            if (running6) {
              v_slot += 1
            }
          }
        }
        locally {
          var v_i = 0
          while ((v_i < 49)) {
            var v_estimate = (v_readings(v_i) - ((v_fitted * v_i) / 8))
            var v_place = v_i
            locally {
              while (((v_place > 0) && (v_intercepts((v_place - 1)) > v_estimate))) {
                v_intercepts(v_place) = v_intercepts((v_place - 1))
                v_place -= 1
              }
            }
            v_intercepts(v_place) = v_estimate
            v_i += 1
          }
        }
        var v_offset = v_intercepts(24)
        var v_residual = 0
        locally {
          var v_i = 0
          while ((v_i < 49)) {
            var v_error = ((v_readings(v_i) - v_offset) - ((v_fitted * v_i) / 8))
            v_residual += (if ((v_error < 0)) (-v_error) else v_error)
            v_i += 1
          }
        }
        v_digest = (((((v_digest * 31) + (11 * (v_fitted + 200))) + (17 * (v_offset + 1000))) + v_residual) % 16777213)
        v_unit += 1
      }
    }
    return v_digest
  }
}

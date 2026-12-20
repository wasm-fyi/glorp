import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_sums = new Array[Int](40)
  private val v_weights = new Array[Int](40)
  private val v_spans = new Array[Int](40)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_meter = 0
      while ((v_meter < 57)) {
        var v_blocks = 0
        locally {
          var v_reading = 0
          while ((v_reading < 40)) {
            var v_value = (((70 + (v_reading * (5 + (v_meter % 17)))) + (((v_reading * 37) + (v_meter * 13)) % 47)) - 23)
            var v_weight = (1 + (((v_reading * 13) + (v_meter * 7)) % 12))
            v_sums(v_blocks) = (v_value * v_weight)
            v_weights(v_blocks) = v_weight
            v_spans(v_blocks) = 1
            v_blocks += 1
            locally {
              var running3 = true
              while (running3 && (v_blocks > 1)) {
                var v_current = (v_blocks - 1)
                var v_previous = (v_current - 1)
                if (((v_sums(v_previous) * v_weights(v_current)) <= (v_sums(v_current) * v_weights(v_previous)))) {
                  running3 = false
                }
                if (running3) {
                  v_sums(v_previous) += v_sums(v_current)
                  v_weights(v_previous) += v_weights(v_current)
                  v_spans(v_previous) += v_spans(v_current)
                  v_blocks -= 1
                }
              }
            }
            v_reading += 1
          }
        }
        var v_sample = 0
        locally {
          var v_block = 0
          while ((v_block < v_blocks)) {
            var v_value = ((v_sums(v_block) * 128) / v_weights(v_block))
            locally {
              var v_iteration_0 = 0
              while ((v_iteration_0 < v_spans(v_block))) {
                v_digest = ((((v_digest * 31) + (7 * v_value)) + (11 * v_sample)) % 16777213)
                v_sample += 1
                v_iteration_0 += 1
              }
            }
            v_block += 1
          }
        }
        v_meter += 1
      }
    }
    return v_digest
  }
}

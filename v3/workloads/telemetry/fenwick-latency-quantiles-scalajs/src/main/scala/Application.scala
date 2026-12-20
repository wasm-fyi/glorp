import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_counts = new Array[Int](1025)
  private val v_ring = new Array[Int](113)

  private def p_update(v_bin: Int, v_change: Int): Unit = {
    var v_index = (v_bin + 1)
    locally {
      while ((v_index <= 1024)) {
        v_counts(v_index) += v_change
        v_index += (v_index & (-v_index))
      }
    }
    ()
  }

  private def p_select(v_ordinal: Int): Int = {
    var v_index = 0
    var v_rank = v_ordinal
    locally {
      var v_step = 1024
      while ((v_step > 0)) {
        var v_next = (v_index + v_step)
        if (((v_next <= 1024) && (v_counts(v_next) < v_rank))) {
          v_index = v_next
          v_rank -= v_counts(v_next)
        }
        v_step /= 2
      }
    }
    return v_index
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_region = 0
      while ((v_region < 61)) {
        locally {
          var v_i = 0
          while ((v_i < 1025)) {
            v_counts(v_i) = 0
            v_i += 1
          }
        }
        locally {
          var v_sample = 0
          while ((v_sample < 931)) {
            var v_column = (v_sample % 113)
            if ((v_sample >= 113)) {
              p_update(v_ring(v_column), (-1))
            }
            var v_latency = ((((17 * v_sample) + ((v_sample / 11) * (31 + v_region))) + (v_region * 49)) % 607)
            if ((((v_region + (v_sample / 31)) % 13) < 3)) {
              v_latency += 411
            }
            v_ring(v_column) = v_latency
            p_update(v_latency, 1)
            if (((v_sample >= 112) && ((v_sample % 7) == 0))) {
              var v_median = p_select(57)
              var v_high = p_select(108)
              var v_peak = p_select(112)
              v_digest = (((((31 * v_digest) + (17 * v_median)) + (7 * v_high)) + v_peak) % 16777213)
            }
            v_sample += 1
          }
        }
        v_region += 1
      }
    }
    return v_digest
  }
}

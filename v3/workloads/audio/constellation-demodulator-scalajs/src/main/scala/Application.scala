import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val real_part = new Array[Int](1752)
  private val imag_part = new Array[Int](1752)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (burst <- (0) until (47)) {
          val baseline_i = (burst * 13) % 31 - 15
          val baseline_q = (burst * 17) % 29 - 14
          for (i <- (0) until (1752)) {
              val symbol = (i * 57 + i / 19 * 37 + burst * 31) % 16
              val expected_i = if (i < 32) { -54 } else { 36 * (symbol % 4) - 54 }
              val expected_q = if (i < 32) { 54 } else { 36 * (symbol / 4) - 54 }
              val offset_i = (i * 13 + burst * 17 + i / 11 * 3) % 29 - 14
              val offset_q = (i * 7 + burst * 19 + i / 31 * 3) % 27 - 13
              real_part(i) = expected_i + baseline_i + offset_i
              imag_part(i) = expected_q + baseline_q + offset_q
          }
          var mean_i = 0
          var mean_q = 0
          for (pilot <- (0) until (32)) {
              mean_i += real_part(pilot) + 54
              mean_q += imag_part(pilot) - 54
          }
          mean_i /= 32
          mean_q /= 32
          for (i <- (32) until (1752)) {
              val measured_i = real_part(i) - mean_i
              val measured_q = imag_part(i) - mean_q
              var best = 99999
              var label = 0
              for (symbol <- (0) until (16)) {
                  val dx = measured_i - (36 * (symbol % 4) - 54)
                  val dy = measured_q - (36 * (symbol / 4) - 54)
                  val distance = dx * dx + dy * dy
                  if (distance < best) {
                      best = distance
                      label = symbol
                  }
              }
              digest = (digest * 31 + label * 7 + best % 101) % 16777213
          }
      }
      return digest
  }
}

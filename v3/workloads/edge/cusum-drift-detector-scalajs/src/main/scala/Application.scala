import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val scan = new Array[Int](9500)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (probe <- (0) until (31)) {
          val calibration = 230 + 7 * probe
          for (sample <- (0) until (9500)) {
              val regime = (sample / 313 + probe * 7) % 11
              val offset = if (regime < 4) { 12 + probe % 7 } else if (regime < 7) { -(11 + probe % 7) } else { 0 }
              scan(sample) = calibration + offset + (sample * 17 + probe * 11 + sample / 43 * 13) % 23 - 11
          }
          var upper = 0
          var lower = 0
          var last_report = -40
          for (i <- (0) until (9500)) {
              val deviation = scan(i) - calibration
              upper += deviation - 4
              lower -= deviation + 4
              if (upper < 0) {
                  upper = 0
              }
              if (lower < 0) {
                  lower = 0
              }
              if (i - last_report >= 35 && (upper >= 84 || lower >= 84)) {
                  val direction = if (upper > lower) { 1 } else { 2 }
                  digest = (digest * 31 + i * 3 + 11 * direction + (upper + lower) % 17) % 16777213
                  upper = 0
                  lower = 0
                  last_report = i
              }
          }
      }
      return digest
  }
}

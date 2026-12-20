import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val snow = new Array[Int](48)
  private val frozen = new Array[Int](48)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (year <- (0) until (33)) {
          for (basin <- (0) until (48)) {
              snow(basin) = 410 + basin * 13
              frozen(basin) = 39
          }
          for (day <- (0) until (180)) {
              val loose_season = day / 6 - 15
              for (basin <- (0) until (48)) {
                  val temp = loose_season + (day * 19 + basin * 13 + year * 17) % 17 - 8 - basin / 11
                  val rain = (day * 13 + basin * 31 + year * 7 + day / 19 * 11) % 38
                  var surface = 0
                  if (temp <= 0) {
                      snow(basin) += rain
                      val freeze = frozen(basin) - temp
                      frozen(basin) = if (freeze > 90) { 90 } else { freeze }
                  } else {
                      var potential = temp * (3 + basin % 4) + rain / 3
                      val thaw = if (potential > frozen(basin)) { frozen(basin) } else { potential }
                      frozen(basin) -= thaw
                      potential -= thaw
                      val water = if (potential > snow(basin)) { snow(basin) } else { potential }
                      snow(basin) -= water
                      surface = water + rain
                  }
                  if (day % 3 == 0) {
                      digest = (digest * 31 + surface * 17 + snow(basin) + frozen(basin) * 3) % 16777213
                  }
              }
          }
      }
      return digest
  }
}

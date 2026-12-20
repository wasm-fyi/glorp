import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val correction = new Array[Int](88)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (calibration <- (0) until (28)) {
          for (temp <- (0) until (8)) {
              for (effort <- (0) until (11)) {
                  correction(temp * 11 + effort) =
                      (temp * 17 + effort * effort * 9 + calibration * 7) % 255 - 91
              }
          }
          for (observation <- (0) until (3900)) {
              val effort_coordinate = (observation * 137 + observation / 21 * 17) % 640
              val temp_coordinate = (observation * 23 + calibration * 17 + observation / 17 * 3) % 448
              val column = effort_coordinate / 64
              val row = temp_coordinate / 64
              val fx = effort_coordinate % 64
              val fy = temp_coordinate % 64
              val index = row * 11 + column
              val low = correction(index) * (64 - fx) + correction(index + 1) * fx
              val high = correction(index + 11) * (64 - fx) + correction(index + 12) * fx
              val adjustment = (low * (64 - fy) + high * fy) / 4096
              val nominal = effort_coordinate * 21 / 64 + 47
              digest = (digest * 31 + nominal + adjustment + 111) % 16777213
          }
      }
      return digest
  }
}

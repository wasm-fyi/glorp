import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val current = new Array[Int](1280)
  private val source = new Array[Int](1280)
  private val missing = new Array[Int](1280)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (plate <- (0) until (27)) {
          for (index <- (0) until (1280)) {
              val x = index % 40
              val y = index / 40
              val intensity = (x * 7 + y * 13 + x * y + plate * 11) % 256
              val center_x = 10 + plate * 3 % 22
              val center_y = 6 + plate * 5 % 20
              val dx = x - center_x
              val dy = y - center_y
              val damaged = x > 0 && x < 39 && y > 0 && y < 31 && dx * dx * 2 + dy * dy < 40
              missing(index) = if (damaged) { 1 } else { 0 }
              source(index) = if (damaged) { 128 } else { intensity }
              current(index) = source(index)
          }
          for (ignored <- (0) until (28)) {
              for (index <- (41) until (1239)) {
                  if (missing(index) == 1) {
                      current(index) = (source(index - 1) + source(index + 1) +
                          source(index - 40) + source(index + 40) + 2) / 4
                  }
              }
              for (index <- (41) until (1239)) {
                  if (missing(index) == 1) {
                      source(index) = current(index)
                  }
              }
          }
          for (index <- (0) until (1280)) {
              if (missing(index) == 1) {
                  digest = (digest * 31 + index * 3 + current(index)) % 16777213
              }
          }
      }
      return digest
  }
}

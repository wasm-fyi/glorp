import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val previous = new Array[Int](65)
  private val current = new Array[Int](65)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      val infinity = 1000000
      var digest = 17
      for (sensor <- (0) until (91)) {
          for (j <- (0) until (65)) {
              previous(j) = infinity
          }
          previous(0) = 0
          for (i <- (1) until (65)) {
              for (j <- (0) until (65)) {
                  current(j) = infinity
              }
              val first = if (i > 9) { i - 9 } else { 1 }
              val last = if (i < 55) { i + 9 } else { 64 }
              val position_a = i + (sensor % 7)
              val a = (position_a * 13 + position_a / 9 * 17 + sensor * 31) % 97
              for (j <- (first) until (last + 1)) {
                  val position_b = j + (sensor + j / 13) % 7
                  val b = (position_b * 13 + position_b / 9 * 17 + sensor * 31) % 97
                  val best = previous(j - 1)
                  var cost = best
                  if (previous(j) + 5 < cost) {
                      cost = previous(j) + 5
                  }
                  if (current(j - 1) + 5 < cost) {
                      cost = current(j - 1) + 5
                  }
                  val difference = if (a >= b) { a - b } else { b - a }
                  current(j) = cost + difference
              }
              for (j <- (0) until (65)) {
                  previous(j) = current(j)
              }
          }
          digest = (digest * 31 + 11 * previous(64) + sensor) % 16777213
      }
      return digest
  }
}

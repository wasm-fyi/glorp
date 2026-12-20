import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val position = new Array[Int](102)
  private val tangent = new Array[Int](102)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (clip <- (0) until (43)) {
          for (track <- (0) until (6)) {
              for (key <- (0) until (17)) {
                  val i = track * 17 + key
                  position(i) = (key * 43 + clip * 17 + track * 51 + key / 3 * 29) % 271 - 130
                  tangent(i) = (key * 11 + track * 13 + clip * 17) % 57 - 28
              }
          }
          for (frame <- (0) until (704)) {
              val elapsed = frame * 11 % 704
              val key = elapsed / 44
              val t = elapsed % 44
              val a = t * t * (2 * t - 3 * 44) + 44 * 44 * 44
              val b = t * (t - 44) * (t - 44)
              val c = t * t * (3 * 44 - 2 * t)
              val d = t * t * (t - 44)
              for (track <- (0) until (6)) {
                  val index = track * 17 + key
                  val value = (a * position(index) + b * tangent(index) +
                      c * position(index + 1) + d * tangent(index + 1)) / (44 * 44 * 44)
                  digest = (digest * 31 + value + 184 + 11 * track) % 16777213
              }
          }
      }
      return digest
  }
}

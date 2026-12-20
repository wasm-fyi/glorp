import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val values = new Array[Int](1155)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (track <- (0) until (41)) {
          for (sample <- (0) until (1155)) {
              val period = (sample + track * 7) % 89
              val triangle = if (period < 44) { period } else { 88 - period }
              val spike = if (sample % 79 == track) { 800 } else { 0 }
              values(sample) = triangle * 23 + (sample / 61 * 7 + track) % 29 + spike
          }
          var anchor = 0
          for (bucket <- (0) until (64)) {
              val start = 1 + bucket * 18
              val next_bucket = start + 18
              var mean_x = 0
              var mean_y = 0
              var samples = 0
              for (i <- (next_bucket) until (next_bucket + 18)) {
                  if (i < 1155) {
                      mean_x += i
                      mean_y += values(i)
                      samples += 1
                  }
              }
              var best = start
              var best_area = -1
              for (i <- (start) until (next_bucket)) {
                  val signed_area = (i - anchor) * (mean_y - samples * values(anchor)) -
                      (values(i) - values(anchor)) * (mean_x - samples * anchor)
                  val area = if (signed_area < 0) { -signed_area } else { signed_area }
                  if (area > best_area) {
                      best = i
                      best_area = area
                  }
              }
              digest = (digest * 31 + best * 7 + values(best)) % 16777213
              anchor = best
          }
      }
      return digest
  }
}

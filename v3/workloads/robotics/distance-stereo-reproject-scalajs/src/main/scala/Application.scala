import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val disparity = new Array[Int](1536)
  private val depth = new Array[Int](1536)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (capture <- (0) until (49)) {
          for (i <- (0) until (1536)) {
              val x = i % 64
              val y = i / 64
              val missing = (x * 13 + y * 17 + capture * 5) % 19 < 2
              disparity(i) = if (missing) { 0 } else { 16 + (x * 9 + y * 29 + capture * 31) % 71 }
          }
          for (y <- (0) until (24)) {
              for (x <- (0) until (64)) {
                  val i = y * 64 + x
                  var distance = disparity(i)
                  if (distance == 0 && x > 0 && x < 63) {
                      val left = disparity(i - 1)
                      val right = disparity(i + 1)
                      if (left > 0 && right > 0 && left - right < 24 && right - left < 24) {
                          distance = (left + right + 1) / 2
                      }
                  }
                  if (distance == 0) {
                      depth(i) = 0
                  } else {
                      depth(i) = (92160 + distance / 2) / distance
                  }
              }
          }
          for (i <- (0) until (1536)) {
              if (depth(i) != 0) {
                  val lateral = (i % 64 - 32) * depth(i) / 384
                  val dig = depth(i) + lateral + 1
                  digest = (digest * 31 + dig) % 16777213
              }
          }
      }
      return digest
  }
}

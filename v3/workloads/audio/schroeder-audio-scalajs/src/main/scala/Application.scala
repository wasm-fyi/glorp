import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val long_delay = new Array[Int](389)
  private val short_delay = new Array[Int](233)
  private val diffusion = new Array[Int](71)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (mix <- (0) until (19)) {
          for (i <- (0) until (389)) {
              long_delay(i) = 0
          }
          for (i <- (0) until (233)) {
              short_delay(i) = 0
          }
          for (i <- (0) until (71)) {
              diffusion(i) = 0
          }
          for (sample <- (0) until (4900)) {
              val phase = (sample * (19 + mix) + sample / 32 * 11) % 511
              var signal = (phase - 255) * 9
              if (sample % 317 < 3) {
                  signal += 3390
              }
              val first = sample % 389
              val second = sample % 233
              val third = sample % 71
              val delayed_a = long_delay(first)
              val delayed_b = short_delay(second)
              val delayed_c = diffusion(third)
              long_delay(first) = signal + delayed_a * (23 + mix) / 64
              short_delay(second) = signal + delayed_b * (37 - mix) / 64
              val comb = (delayed_a + delayed_b) / 2
              diffusion(third) = comb + delayed_c * 17 / 32
              val wet = delayed_c - comb * 17 / 32
              val digital = (signal * 3 + wet * 5) / 8
              if (sample % 11 == 0) {
                  digest = (digest * 31 + digital + 16000) % 16777213
              }
          }
      }
      return digest
  }
}

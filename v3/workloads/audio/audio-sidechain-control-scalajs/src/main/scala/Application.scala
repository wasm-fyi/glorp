import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val input = new Array[Int](2048)
  private val control = new Array[Int](2048)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (take <- (0) until (47)) {
          for (i <- (0) until (2048)) {
              val signal = (i * 17 + take * 31 + i / 51 * 5) % 511
              input(i) = (signal - 255) * 47
              control(i) = (i * 51 + take * 11 + i / 37 * 29) % 20001
          }
          var envelope = 0
          var gain = 4096
          for (i <- (0) until (2048)) {
              val weight = if (control(i) > envelope) { 5 } else { 71 }
              envelope = (envelope * weight + control(i) * (72 - weight)) / 72
              val threshold = 2400 + take * 71 % 2900
              var desired = 4096
              if (envelope > threshold) {
                  desired = (threshold + (envelope - threshold) / 4) * 4096 / envelope
              }
              val balance = if (desired < gain) { 2 } else { 15 }
              gain = (gain * balance + desired * (16 - balance)) / 16
              val sample = input(i) * gain / 4096
              digest = (digest * 31 + sample + 16000 + envelope % 111) % 16777213
          }
      }
      return digest
  }
}

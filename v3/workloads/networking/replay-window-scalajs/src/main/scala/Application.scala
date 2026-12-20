import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val seen = new Array[Int](768)
  private val high = new Array[Int](16)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      for (i <- (0) until (768)) {
          seen(i) = -1
      }
      for (i <- (0) until (16)) {
          high(i) = 65515 + i
      }

      var digest = 17
      for (tick <- (0) until (4832)) {
          val lane = (tick * 13 + tick / 21) % 16
          var absolute = 65500 + tick / 5 + lane
          if (tick % 11 < 3) {
              absolute -= (tick * 9) % 55
          }
          val wire = absolute % 65536
          val center = high(lane)
          val offset = (wire - center % 65536 + 98304) % 65536 - 32768
          val sequence = center + offset
          var status = 1
          if (offset <= -48) {
              status = 3
          } else {
              val slot = lane * 48 + sequence % 48
              if (seen(slot) == sequence) {
                  status = 2
              } else {
                  seen(slot) = sequence
                  if (sequence > center) {
                      high(lane) = sequence
                  }
              }
          }
          digest = (digest * 31 + lane * 3 + status * 113 + wire % 149) % 16777213
      }
      return digest
  }
}

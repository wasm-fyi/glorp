import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val stock = new Array[Int](32)
  private val pipeline = new Array[Int](384)
  private val estimate = new Array[Int](32)
  private val pending = new Array[Int](32)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (scenario <- (0) until (53)) {
          for (i <- (0) until (384)) {
              pipeline(i) = 0
          }
          for (part <- (0) until (32)) {
              stock(part) = 51 + (part * 7 + scenario * 31) % 63
              estimate(part) = 96
              pending(part) = 0
          }
          for (day <- (0) until (138)) {
              for (part <- (0) until (32)) {
                  val open = part * 12 + day % 12
                  val arriving = pipeline(open)
                  stock(part) += arriving
                  pending(part) -= arriving
                  pipeline(open) = 0
                  val rush = if ((day + part * 3 + scenario) % 37 < 4) { 15 } else { 0 }
                  val demand = (day * 11 + part * 19 + scenario * 7 + day / 13 * 17) % 21 + rush
                  val provided = if (stock(part) < demand) { stock(part) } else { demand }
                  stock(part) -= provided
                  estimate(part) = (7 * estimate(part) + demand * 8) / 8
                  val lead = 2 + (day / 13 + part * 3 + scenario) % 9
                  val safety = 10 + part % 11
                  val target = estimate(part) * (lead + 2) / 8 + safety
                  val position = stock(part) + pending(part)
                  if (position < target) {
                      val packs = (target - position + 7) / 8
                      val units = packs * 8
                      val slot = part * 12 + (day + lead) % 12
                      pipeline(slot) += units
                      pending(part) += units
                      digest = (digest * 31 + 7 * units + day) % 16777213
                  }
                  digest = (digest * 31 + 17 * (demand - provided) + stock(part) + part) % 16777213
              }
          }
      }
      return digest
  }
}

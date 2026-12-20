import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val voltage = new Array[Int](156)
  private val next_voltage = new Array[Int](156)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (board <- (0) until (53)) {
          for (node <- (0) until (156)) {
              voltage(node) = 0
          }
          for (tick <- (0) until (152)) {
              val supply = if (tick % 41 < 26) { 950 + board * 17 } else { 140 + board * 3 }
              for (node <- (0) until (156)) {
                  val row = node / 13
                  val column = node % 13
                  val nv = voltage(node)
                  val left = if (column == 0) { supply } else { voltage(node - 1) }
                  val right = if (column == 12) { 0 } else { voltage(node + 1) }
                  val up = if (row == 0) { nv } else { voltage(node - 13) }
                  val down = if (row == 11) { nv } else { voltage(node + 13) }
                  val lateral = 1 + (node * 7 + board) % 3
                  val vertical = 1 + (node * 17 + board * 13) % 3
                  val capacitance = 15 + (board * 19 + node * 5) % 21
                  val divisor = capacitance + 2 * lateral + 2 * vertical
                  next_voltage(node) = (capacitance * nv + lateral * (left + right) +
                      vertical * (up + down)) / divisor
              }
              for (node <- (0) until (156)) {
                  voltage(node) = next_voltage(node)
              }
              if (tick % 7 == 0) {
                  val drop = voltage(36) + voltage(75) * 2 + voltage(91) * 3 + voltage(142) * 5
                  digest = (digest * 31 + 17 * drop + tick) % 16777213
              }
          }
      }
      return digest
  }
}

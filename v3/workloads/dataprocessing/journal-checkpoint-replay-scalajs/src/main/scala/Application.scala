import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val keys = new Array[Int](2112)
  private val changes = new Array[Int](2112)
  private val balances = new Array[Int](64)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (ledger <- (0) until (41)) {
          for (key <- (0) until (64)) {
              balances(key) = 0
          }
          for (event <- (0) until (2112)) {
              keys(event) = (event * 13 + event / 21 * 17 + ledger * 19) % 64
              changes(event) = (event * 41 + event / 19 * 7 + ledger * 13) % 79 - 37
          }
          var applied = 0
          for (query <- (0) until (132)) {
              val checkpoint = (query * 79 + query / 17 * 53 + ledger * 23) % 2112
              while (applied < checkpoint) {
                  balances(keys(applied)) += changes(applied)
                  applied += 1
              }
              while (applied > checkpoint) {
                  applied -= 1
                  balances(keys(applied)) -= changes(applied)
              }
              for (i <- (0) until (8)) {
                  val key = (query * 3 + i * 13 + ledger * 7) % 64
                  digest = (digest * 31 + 11 * key + balances(key) + 50000) % 16777213
              }
          }
      }
      return digest
  }
}

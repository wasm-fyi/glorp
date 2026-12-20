import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val pages = new Array[Int](27)
  private val accessed = new Array[Int](27)
  private val dirty = new Array[Int](27)
  private val owner = new Array[Int](176)


  @WasmExport("benchmark")
  def benchmark(): Int = {
      var digest = 17
      for (tenant <- (0) until (53)) {
          for (i <- (0) until (176)) {
              owner(i) = -1
          }
          for (i <- (0) until (27)) {
              pages(i) = -1
              accessed(i) = 0
              dirty(i) = 0
          }
          var hand = 0
          for (operation <- (0) until (2411)) {
              val phase = (operation / 113 + tenant * 5) % 8
              val page = (phase * 17 + operation * 13 + operation / 41 * 31) % 176
              var entry = owner(page)
              var outcome = 1
              if (entry < 0) {
                  outcome = 5
                  while (accessed(hand) != 0) {
                      accessed(hand) = 0
                      hand = (hand + 1) % 27
                  }
                  entry = hand
                  if (pages(entry) >= 0) {
                      owner(pages(entry)) = -1
                      if (dirty(entry) != 0) {
                          outcome += 17
                      }
                  }
                  dirty(entry) = 0
                  pages(entry) = page
                  owner(page) = entry
                  hand = (hand + 1) % 27
              }
              accessed(entry) = 1
              if ((operation + tenant * 7) % 31 < 7) {
                  dirty(entry) = 1
              }
              digest = (digest * 31 + 11 * page + 7 * outcome + hand) % 16777213
          }
      }
      return digest
  }
}

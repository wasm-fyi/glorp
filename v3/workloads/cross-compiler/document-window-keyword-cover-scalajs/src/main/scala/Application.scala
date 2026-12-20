import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
  private val terms = new Array[Int](2048)
  private val required = new Array[Int](64)
  private val seen = new Array[Int](64)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var volume = 0
    while (volume < 26) {
      var pos = 0
      while (pos < 2048) {
        terms(pos) = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64
        pos = pos + 1
      }
      var request = 0
      while (request < 80) {
        var term = 0
        while (term < 64) {
          required(term) = 0
          seen(term) = 0
          term = term + 1
        }
        var remaining = 5 + request % 11
        var size = remaining
        var keyword = 0
        while (keyword < size) {
          term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64
          required(term) = required(term) + 1
          keyword = keyword + 1
        }
        var left = 0
        var right = 0
        var best = 2049
        var earliest = 2048
        while (right < 2048) {
          term = terms(right)
          if (seen(term) < required(term)) {
            remaining = remaining - 1
          }
          seen(term) = seen(term) + 1
          while (remaining == 0) {
            var length = right - left + 1
            if (length < best) {
              best = length
              earliest = left
            }
            term = terms(left)
            seen(term) = seen(term) - 1
            if (seen(term) < required(term)) {
              remaining = remaining + 1
            }
            left = left + 1
          }
          right = right + 1
        }
        digest = mix(digest, earliest)
        digest = mix(digest, best)
        request = request + 1
      }
      volume = volume + 1
    }
    return digest
  }
}

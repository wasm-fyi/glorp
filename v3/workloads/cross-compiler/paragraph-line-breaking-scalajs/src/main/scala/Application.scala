import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Lays out variable-width paragraphs using cubic raggedness, break penalties and line reconstruction.
  private val word_width = new Array[Int](384)
  private val break_fee = new Array[Int](384)
  private val plan_cost = new Array[Int](385)
  private val line_stop = new Array[Int](384)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var document = 0
    while (document < 40) {
      var words = 300 + (document * 47) % 85
      var margin = 92 + document % 41
      var pos = 0
      while (pos < words) {
        word_width(pos) = 2 + (pos * 13 + document * 7 + (pos / 11) * 19) % 19
        break_fee(pos) = (pos * 19 + document * 17) % 79
        pos = pos + 1
      }
      plan_cost(words) = 0
      pos = words
      while (pos > 0) {
        pos = pos - 1
        var width = 0
        var best = 100000000
        var best_end = pos + 1
        var next_pos = pos
        while (next_pos < words && width <= margin) {
          width = width + word_width(next_pos)
          if (width <= margin) {
            var remaining = margin - width
            var fee = plan_cost(next_pos + 1)
            if (next_pos + 1 < words) {
              fee = fee + remaining * remaining * remaining + break_fee(next_pos)
            }
            if (fee < best) {
              best = fee
              best_end = next_pos + 1
            }
          }
          width = width + 2
          next_pos = next_pos + 1
        }
        plan_cost(pos) = best
        line_stop(pos) = best_end
      }
      digest = mix(digest, plan_cost(0))
      pos = 0
      while (pos < words) {
        var next_pos = line_stop(pos)
        digest = mix(digest, next_pos - pos)
        pos = next_pos
      }
      document = document + 1
    }
    return digest
  }
}

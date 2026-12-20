import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Weighted edit distance and edit-script reconstruction for document revisions.
  private val left = new Array[Int](320)
  private val right = new Array[Int](301)
  private val score = new Array[Int](97263)
  private val step = new Array[Int](97263)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var revision = 0
    while (revision < 12) {
      var i = 0
      while (i < 320) {
        left(i) = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79
        i = i + 1
      }
      var j = 0
      while (j < 301) {
        right(j) = left(j + (j / 63) * 3)
        if ((j + revision) % 11 == 0) {
          right(j) = (right(j) + j) % 79
        }
        j = j + 1
      }
      i = 0
      while (i <= 320) {
        score(i * 302) = i * 3
        step(i * 302) = 1
        i = i + 1
      }
      j = 0
      while (j <= 301) {
        score(j) = j * 4
        step(j) = 2
        j = j + 1
      }
      i = 1
      while (i <= 320) {
        j = 1
        while (j <= 301) {
          var cell = i * 302 + j
          var subCost = 6
          if (left(i - 1) == right(j - 1)) {
            subCost = 0
          }
          var best = score(cell - 303) + subCost
          var move = 0
          if (score(cell - 302) + 3 < best) {
            best = score(cell - 302) + 3
            move = 1
          }
          if (score(cell - 1) + 4 < best) {
            best = score(cell - 1) + 4
            move = 2
          }
          score(cell) = best
          step(cell) = move
          j = j + 1
        }
        i = i + 1
      }
      i = 320
      j = 301
      digest = mix(digest, score(i * 302 + j))
      while (i != 0 || j != 0) {
        var move = step(i * 302 + j)
        digest = mix(digest, move)
        if (move != 2) {
          i = i - 1
        }
        if (move != 1) {
          j = j - 1
        }
      }
      revision = revision + 1
    }
    return digest
  }
}

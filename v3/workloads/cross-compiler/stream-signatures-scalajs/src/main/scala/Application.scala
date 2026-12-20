import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Aho-Corasick matching over symbol streams with inherited suffix matches.
  private val edge = new Array[Int](16384)
  private val fail = new Array[Int](1024)
  private val output = new Array[Int](1024)
  private val queue = new Array[Int](1024)
  def symbol(word: Int, offset: Int, dictionary: Int): Int = {
    return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16
  }
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var dictionary = 0
    while (dictionary < 16) {
      var i = 0
      while (i < 16384) {
        edge(i) = 0
        i = i + 1
      }
      i = 0
      while (i < 1024) {
        fail(i) = 0
        output(i) = 0
        i = i + 1
      }
      var nodes = 1
      var word = 0
      while (word < 96) {
        var length = 2 + (word + dictionary) % 8
        var pos = 0
        var state = 0
        while (pos < length) {
          var key = state * 16 + symbol(word, pos, dictionary)
          if (edge(key) == 0) {
            edge(key) = nodes
            nodes = nodes + 1
          }
          state = edge(key)
          pos = pos + 1
        }
        output(state) = output(state) + word + 1
        word = word + 1
      }
      var read = 0
      var written = 0
      i = 0
      while (i < 16) {
        if (edge(i) != 0) {
          queue(written) = edge(i)
          written = written + 1
        }
        i = i + 1
      }
      while (read < written) {
        var node = queue(read)
        read = read + 1
        i = 0
        while (i < 16) {
          var slot = node * 16 + i
          var next = edge(slot)
          var fallback = edge(fail(node) * 16 + i)
          if (next == 0) {
            edge(slot) = fallback
          } else {
            fail(next) = fallback
            output(next) = output(next) + output(fallback)
            queue(written) = next
            written = written + 1
          }
          i = i + 1
        }
      }
      var state = 0
      i = 0
      while (i < 16384) {
        var slot = i % 29
        var word = (i / 29 * 37 + dictionary * 13) % 96
        var ch = ((i * 893 + (i / 7) * 71) / 13) % 16
        if (slot < 2 + (word + dictionary) % 8) {
          ch = symbol(word, slot, dictionary)
        }
        state = edge(state * 16 + ch)
        digest = mix(digest, output(state))
        i = i + 1
      }
      dictionary = dictionary + 1
    }
    return digest
  }
}

import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
  private val trans = new Array[Int](24576)
  private val links = new Array[Int](3072)
  private val lengths = new Array[Int](3072)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var document = 0
    while (document < 26) {
      var i = 0
      while (i < 24576) {
        trans(i) = 0
        i = i + 1
      }
      links(1) = 0
      lengths(1) = 0
      var used = 2
      var last = 1
      var pos = 0
      while (pos < 1440) {
        var symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
        var fresh = used
        used = used + 1
        lengths(fresh) = lengths(last) + 1
        var cursor = last
        var updating = 1
        while (cursor > 0 && updating > 0) {
          var edge = 8 * cursor + symbol
          if (trans(edge) == 0) {
            trans(edge) = fresh
            cursor = links(cursor)
          } else {
            updating = 0
          }
        }
        if (cursor == 0) {
          links(fresh) = 1
        } else {
          var target = trans(8 * cursor + symbol)
          if (lengths(cursor) + 1 == lengths(target)) {
            links(fresh) = target
          } else {
            var copy = used
            used = used + 1
            lengths(copy) = lengths(cursor) + 1
            links(copy) = links(target)
            i = 0
            while (i < 8) {
              trans(8 * copy + i) = trans(8 * target + i)
              i = i + 1
            }
            updating = 1
            while (cursor > 0 && updating > 0) {
              var edge = 8 * cursor + symbol
              if (trans(edge) == target) {
                trans(edge) = copy
                cursor = links(cursor)
              } else {
                updating = 0
              }
            }
            links(target) = copy
            links(fresh) = copy
          }
        }
        last = fresh
        pos = pos + 1
      }
      var query_id = 0
      while (query_id < 512) {
        var origin = (query_id * 71 + document * 29) % 1384
        var size = 3 + (query_id * 31 + document * 21) % 53
        var state = 1
        var matched = 0
        while (matched < size && state > 0) {
          pos = origin + matched
          var symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8
          if (query_id % 3 == 0 && matched == size / 2) {
            symbol = (symbol + 3) % 8
          }
          state = trans(8 * state + symbol)
          if (state > 0) {
            matched = matched + 1
          }
        }
        digest = mix(digest, matched)
        query_id = query_id + 1
      }
      document = document + 1
    }
    return digest
  }
}

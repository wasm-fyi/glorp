import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Updates an inverted posting bitmap and answers offset ranks and selected document positions.
  private val posting = new Array[Int](6144)
  private val block_count = new Array[Int](96)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var index_id = 0
    while (index_id < 32) {
      var group = 0
      var total = 0
      while (group < 96) {
        block_count(group) = 0
        var local_pos = 0
        while (local_pos < 64) {
          var doc = group * 64 + local_pos
          var match_id = 0
          if ((doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37) {
            match_id = 1
          }
          posting(doc) = match_id
          block_count(group) = block_count(group) + match_id
          total = total + match_id
          local_pos = local_pos + 1
        }
        group = group + 1
      }
      var query_id = 0
      while (query_id < 3072) {
        var doc = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144
        group = doc / 64
        if (query_id % 4 == 1) {
          var difference = 1 - 2 * posting(doc)
          posting(doc) = 1 - posting(doc)
          block_count(group) = block_count(group) + difference
          total = total + difference
        } else if (query_id % 4 == 2) {
          var wanted = 1 + (query_id * 181 + index_id * 173) % total
          group = 0
          var advancing = 1
          while (advancing > 0) {
            if (wanted > block_count(group)) {
              wanted = wanted - block_count(group)
              group = group + 1
            } else {
              advancing = 0
            }
          }
          doc = group * 64
          while (wanted > 0) {
            wanted = wanted - posting(doc)
            doc = doc + 1
          }
          digest = mix(digest, doc - 1)
        } else {
          var earlier = 0
          var rank = 0
          while (earlier < group) {
            rank = rank + block_count(earlier)
            earlier = earlier + 1
          }
          var cursor = group * 64
          while (cursor < doc) {
            rank = rank + posting(cursor)
            cursor = cursor + 1
          }
          digest = mix(digest, rank)
        }
        query_id = query_id + 1
      }
      digest = mix(digest, total)
      index_id = index_id + 1
    }
    return digest
  }
}

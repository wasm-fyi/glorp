import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Interprets signed comparisons and nullable three-valued predicates over batched observation records.
  private val instructions = new Array[Int](9)
  private val stack_state = new Array[Int](9)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var query_id = 0
    while (query_id < 42) {
      instructions(0) = 0
      instructions(1) = 1
      instructions(2) = 4 + query_id % 2
      instructions(3) = 2
      instructions(4) = 3
      instructions(5) = 5 - query_id % 2
      instructions(6) = 4 + (query_id / 2) % 2
      instructions(7) = 6
      instructions(8) = 6 + query_id % 2
      var row = 0
      var matches = 0
      var nulls = 0
      while (row < 4096) {
        var index = 0
        var depth = 0
        while (index < 9) {
          var opcode = instructions(index)
          if (opcode < 4) {
            var sample = (row * (53 + opcode * 11) + (row / 19) * 17 + query_id * 23) % 251
            var missing = (row * (31 + opcode * 4) + query_id * 13) % 37
            var limit = 61 + (query_id * 11 + opcode * 31) % 119
            var value = 2
            if (missing > 4) {
              value = 0
              if (sample > limit) {
                value = 1
              }
            }
            stack_state(depth) = value
            depth = depth + 1
          } else if (opcode < 6) {
            var left = stack_state(depth - 2)
            var right = stack_state(depth - 1)
            var value = 2
            if (opcode == 4) {
              if (left == 0 || right == 0) {
                value = 0
              } else if (left == 1 && right == 1) {
                value = 1
              }
            } else {
              if (left == 1 || right == 1) {
                value = 1
              } else if (left == 0 && right == 0) {
                value = 0
              }
            }
            depth = depth - 1
            stack_state(depth - 1) = value
          } else if (opcode == 6) {
            var value = stack_state(depth - 1)
            if (value < 2) {
              stack_state(depth - 1) = 1 - value
            }
          } else {
            var value = stack_state(depth - 1)
            if (value == 2) {
              stack_state(depth - 1) = 0
            }
          }
          var observed = stack_state(0)
          if (index == 8) {
            if (observed == 1) {
              matches = matches + 1
              digest = mix(digest, row)
            } else if (observed == 2) {
              nulls = nulls + 1
            }
          }
          index = index + 1
        }
        row = row + 1
      }
      digest = mix(digest, matches)
      digest = mix(digest, nulls)
      query_id = query_id + 1
    }
    return digest
  }
}

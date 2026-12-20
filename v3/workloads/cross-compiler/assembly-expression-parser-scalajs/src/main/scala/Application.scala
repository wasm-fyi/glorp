import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Parses nested assembly expressions into checked material costs, leaf counts and component depth.
  private val token_stream = new Array[Int](8192)
  private val costs = new Array[Int](128)
  private val leaves = new Array[Int](128)
  private val multiplier = new Array[Int](128)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var plant = 0
    while (plant < 30) {
      var used = 0
      var batch = 0
      while (batch < 128) {
        var layers = 1 + (batch * 37 + plant * 13) % 9
        var level = 0
        while (level < layers) {
          var count = 1 + (batch * 7 + level * 17 + plant * 13) % 3
          token_stream(used) = 1000 + count
          token_stream(used + 1) = 13 + (batch * 19 + level * 31 + plant * 43) % 113
          used = used + 2
          level = level + 1
        }
        level = layers
        while (level > 0) {
          level = level - 1
          token_stream(used) = 21 + (batch * 17 + level * 13 + plant * 37) % 107
          token_stream(used + 1) = 0
          used = used + 2
        }
        batch = batch + 1
      }
      var pos = 0
      var depth = 0
      var most_nested = 0
      var total_cost = 0
      var total_leaves = 0
      while (pos < used) {
        var token = token_stream(pos)
        if (token >= 1000) {
          costs(depth) = 0
          leaves(depth) = 0
          multiplier(depth) = token - 1000
          depth = depth + 1
          if (depth > most_nested) {
            most_nested = depth
          }
        } else if (token == 0) {
          depth = depth - 1
          var product = costs(depth) * multiplier(depth)
          var count = leaves(depth) * multiplier(depth)
          if (depth == 0) {
            total_cost = total_cost + product
            total_leaves = total_leaves + count
            digest = mix(digest, product)
            digest = mix(digest, count)
          } else {
            costs(depth - 1) = costs(depth - 1) + product
            leaves(depth - 1) = leaves(depth - 1) + count
          }
        } else {
          costs(depth - 1) = costs(depth - 1) + token
          leaves(depth - 1) = leaves(depth - 1) + 1
        }
        pos = pos + 1
      }
      digest = mix(digest, total_cost % 16777213)
      digest = mix(digest, total_leaves)
      digest = mix(digest, most_nested)
      plant = plant + 1
    }
    return digest
  }
}

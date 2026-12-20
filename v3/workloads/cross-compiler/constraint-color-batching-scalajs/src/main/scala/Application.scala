import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
  private val incident = new Array[Int](1536)
  private val incidence_next = new Array[Int](3072)
  private val incidence_item = new Array[Int](3072)
  private val forbidden = new Array[Int](128)
  private val batch_color = new Array[Int](1536)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var scene = 0
    while (scene < 32) {
      var node_id = 0
      while (node_id < 1536) {
        incident(node_id) = 0
        node_id = node_id + 1
      }
      var color = 0
      while (color < 128) {
        forbidden(color) = 0
        color = color + 1
      }
      var edge = 0
      while (edge < 1536) {
        var first = (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536
        var second = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536
        var side_id = 0
        while (side_id < 2) {
          node_id = first
          if (side_id == 1) {
            node_id = second
          }
          var item = incident(node_id)
          while (item > 0) {
            var prev = incidence_item(item - 1)
            color = batch_color(prev)
            forbidden(color) = edge + 1
            item = incidence_next(item - 1)
          }
          side_id = side_id + 1
        }
        color = 0
        while (forbidden(color) == edge + 1) {
          color = color + 1
        }
        batch_color(edge) = color
        var base = 2 * edge
        incidence_item(base) = edge
        incidence_item(base + 1) = edge
        incidence_next(base) = incident(first)
        incidence_next(base + 1) = incident(second)
        incident(first) = base + 1
        incident(second) = base + 2
        digest = mix(digest, color)
        edge = edge + 1
      }
      scene = scene + 1
    }
    return digest
  }
}

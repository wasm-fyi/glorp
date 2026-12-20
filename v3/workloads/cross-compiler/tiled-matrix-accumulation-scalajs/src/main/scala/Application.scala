import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
  private val left_map = new Array[Int](3072)
  private val right_map = new Array[Int](3072)
  private val product_map = new Array[Int](2304)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var run_id = 0
    while (run_id < 18) {
      var pos = 0
      while (pos < 3072) {
        var row = pos / 64
        var col = pos % 64
        left_map(pos) = (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57
        right_map(pos) = (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57
        pos = pos + 1
      }
      pos = 0
      while (pos < 2304) {
        product_map(pos) = 0
        pos = pos + 1
      }
      var block_row = 0
      while (block_row < 48) {
        var block_col = 0
        while (block_col < 48) {
          var block_inner = 0
          while (block_inner < 64) {
            var row = block_row
            while (row < block_row + 8) {
              var col = block_col
              while (col < block_col + 8) {
                var value = product_map(row * 48 + col)
                var inner = block_inner
                while (inner < block_inner + 8) {
                  value = value + left_map(row * 64 + inner) * right_map(col * 64 + inner)
                  inner = inner + 1
                }
                product_map(row * 48 + col) = value
                col = col + 1
              }
              row = row + 1
            }
            block_inner = block_inner + 8
          }
          block_col = block_col + 8
        }
        block_row = block_row + 8
      }
      var row = 0
      while (row < 48) {
        var col = 0
        var largest = 0
        var accumulated = 0
        while (col < 48) {
          var value = product_map(row * 48 + col)
          accumulated = accumulated + value
          if (value < 0) {
            value = 0 - value
          }
          if (value > largest) {
            largest = value
          }
          col = col + 1
        }
        digest = mix(digest, largest)
        digest = mix(digest, accumulated + 11000000)
        row = row + 1
      }
      run_id = run_id + 1
    }
    return digest
  }
}

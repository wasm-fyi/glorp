import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
  private val first_frame = new Array[Int](3072)
  private val second_frame = new Array[Int](3072)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var pair_id = 0
    while (pair_id < 18) {
      var sample = 0
      while (sample < 3072) {
        var y = sample / 64
        var x = sample % 64
        first_frame(sample) = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256
        sample = sample + 1
      }
      sample = 0
      while (sample < 3072) {
        var y = sample / 64
        var x = sample % 64
        var sx = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64
        var sy = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48
        second_frame(sample) = (first_frame(sy * 64 + sx) + (sample * 17 + pair_id * 19) % 7) % 256
        sample = sample + 1
      }
      var y = 4
      while (y < 36) {
        var x = 4
        while (x < 52) {
          var vertical = 0
          var winner = 100000
          var mv = 0
          while (vertical < 9) {
            var horizontal = 0
            while (horizontal < 9) {
              var fx = x + horizontal - 4
              var fy = y + vertical - 4
              var error_value = 0
              var j = 0
              while (j < 8) {
                var i = 0
                while (i < 8) {
                  var diff = first_frame((fy + j) * 64 + fx + i) - second_frame((y + j) * 64 + x + i)
                  if (diff < 0) {
                    diff = 0 - diff
                  }
                  error_value = error_value + diff
                  i = i + 1
                }
                j = j + 1
              }
              var dx = horizontal - 4
              var dy = vertical - 4
              error_value = error_value * 17 + dx * dx + dy * dy
              if (error_value < winner) {
                winner = error_value
                mv = 9 * vertical + horizontal
              }
              horizontal = horizontal + 1
            }
            vertical = vertical + 1
          }
          digest = mix(digest, mv)
          digest = mix(digest, winner)
          x = x + 8
        }
        y = y + 8
      }
      pair_id = pair_id + 1
    }
    return digest
  }
}

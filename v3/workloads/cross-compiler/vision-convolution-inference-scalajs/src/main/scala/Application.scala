import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
  private val pixels = new Array[Int](1728)
  private val weights = new Array[Int](162)
  private val features = new Array[Int](2904)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var image_id = 0
    while (image_id < 24) {
      var pos = 0
      while (pos < 1728) {
        var channel = pos % 3
        var x = (pos / 3) % 24
        var y = pos / 72
        pixels(pos) = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63
        pos = pos + 1
      }
      pos = 0
      while (pos < 162) {
        weights(pos) = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8
        pos = pos + 1
      }
      var y = 0
      while (y < 22) {
        var x = 0
        while (x < 22) {
          var output_channel = 0
          while (output_channel < 6) {
            var sum = (output_channel * 71 + image_id * 31) % 256 - 128
            var channel = 0
            while (channel < 3) {
              if (channel % 2 == output_channel % 2) {
                var index = 0
                while (index < 9) {
                  var source_pos = (y + index / 3) * 72 + (x + index % 3) * 3 + channel
                  var filter_pos = output_channel * 27 + channel * 9 + index
                  sum = sum + pixels(source_pos) * weights(filter_pos)
                  index = index + 1
                }
              }
              channel = channel + 1
            }
            sum = sum / 16
            if (sum < 0) {
              sum = 0
            }
            if (sum > 255) {
              sum = 255
            }
            features((y * 22 + x) * 6 + output_channel) = sum
            output_channel = output_channel + 1
          }
          x = x + 1
        }
        y = y + 1
      }
      y = 0
      while (y < 22) {
        var x = 0
        while (x < 22) {
          var channel = 0
          while (channel < 6) {
            var p = (y * 22 + x) * 6 + channel
            var value = features(p)
            if (features(p + 6) > value) {
              value = features(p + 6)
            }
            if (features(p + 132) > value) {
              value = features(p + 132)
            }
            if (features(p + 138) > value) {
              value = features(p + 138)
            }
            digest = mix(digest, value)
            channel = channel + 1
          }
          x = x + 2
        }
        y = y + 2
      }
      image_id = image_id + 1
    }
    return digest
  }
}

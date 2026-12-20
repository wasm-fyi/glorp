import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Sobel gradients, non-maximum suppression and orientation histograms.
  private val pixels = new Array[Int](12288)
  private val gradient = new Array[Int](12288)
  private val orientation = new Array[Int](12288)
  private val histogram = new Array[Int](192)
  def absolute(x: Int): Int = {
    if (x < 0) {
      return -x
    }
    return x
  }
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var frame = 0
    while (frame < 14) {
      var i = 0
      while (i < 12288) {
        var x = i % 128
        var y = i / 128
        pixels(i) = (x * x + y * 9 + frame * 21 + (x / 23) * (y / 14) * 71) % 256
        gradient(i) = 0
        i = i + 1
      }
      i = 0
      while (i < 192) {
        histogram(i) = 0
        i = i + 1
      }
      var y = 1
      while (y < 95) {
        var x = 1
        while (x < 127) {
          var p = y * 128 + x
          var a = pixels(p - 129)
          var b = pixels(p - 128)
          var c = pixels(p - 127)
          var d = pixels(p - 1)
          var f = pixels(p + 1)
          var g = pixels(p + 127)
          var h = pixels(p + 128)
          var j = pixels(p + 129)
          var gx = c + 2 * f + j - a - 2 * d - g
          var gy = g + 2 * h + j - a - 2 * b - c
          var ax = absolute(gx)
          var ay = absolute(gy)
          var dir = 0
          if (ay * 2 < ax) {
            dir = 0
          } else if (ax * 2 < ay) {
            dir = 1
          } else if (gx * gy >= 0) {
            dir = 2
          } else {
            dir = 3
          }
          orientation(p) = dir
          gradient(p) = ax + ay
          x = x + 1
        }
        y = y + 1
      }
      y = 1
      while (y < 95) {
        var x = 1
        while (x < 127) {
          var p = y * 128 + x
          var dir = orientation(p)
          var offset = 1
          if (dir == 1) {
            offset = 128
          } else if (dir == 2) {
            offset = 129
          } else if (dir == 3) {
            offset = 127
          }
          var weight = gradient(p)
          if (weight > gradient(p - offset) && weight >= gradient(p + offset)) {
            var bin = ((y / 16) * 8 + x / 16) * 4 + dir
            histogram(bin) = histogram(bin) + weight
          }
          x = x + 1
        }
        y = y + 1
      }
      i = 0
      while (i < 192) {
        digest = mix(digest, histogram(i))
        i = i + 1
      }
      frame = frame + 1
    }
    return digest
  }
}

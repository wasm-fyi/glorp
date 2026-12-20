import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
  private val pixels = new Array[Int](5120)
  private val costs = new Array[Int](5120)
  private val parents = new Array[Int](5120)
  private val seam = new Array[Int](64)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var frame = 0
    while (frame < 8) {
      var y = 0
      while (y < 64) {
        var x = 0
        while (x < 80) {
          pixels(y * 80 + x) = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256
          x = x + 1
        }
        y = y + 1
      }
      var width = 80
      while (width > 74) {
        y = 0
        while (y < 64) {
          var x = 0
          while (x < width) {
            var p = y * 80 + x
            var l = p
            var r = p
            var u = p
            var d = p
            if (x > 0) {
              l = p - 1
            }
            if (x + 1 < width) {
              r = p + 1
            }
            if (y > 0) {
              u = p - 80
            }
            if (y < 63) {
              d = p + 80
            }
            var gx = pixels(r) - pixels(l)
            var gy = pixels(d) - pixels(u)
            var energy = gx * gx + gy * gy
            var parent = x
            if (y > 0) {
              if (x > 0) {
                parent = x - 1
              }
              if (costs(u) < costs(y * 80 - 80 + parent)) {
                parent = x
              }
              if (x + 1 < width) {
                if (costs(u + 1) < costs(y * 80 - 80 + parent)) {
                  parent = x + 1
                }
              }
              energy = energy + costs(y * 80 - 80 + parent)
            }
            costs(p) = energy
            parents(p) = parent
            x = x + 1
          }
          y = y + 1
        }
        var best = 0
        var candidate = 1
        while (candidate < width) {
          if (costs(5040 + candidate) < costs(5040 + best)) {
            best = candidate
          }
          candidate = candidate + 1
        }
        digest = mix(digest, costs(5040 + best) % 16777213)
        y = 64
        while (y > 0) {
          y = y - 1
          seam(y) = best
          best = parents(y * 80 + best)
        }
        y = 0
        while (y < 64) {
          var x = seam(y)
          digest = mix(digest, x)
          while (x + 1 < width) {
            pixels(y * 80 + x) = pixels(y * 80 + x + 1)
            x = x + 1
          }
          y = y + 1
        }
        width = width - 1
      }
      y = 0
      while (y < 64) {
        var x = 0
        while (x < width) {
          digest = mix(digest, pixels(y * 80 + x))
          x = x + 1
        }
        y = y + 1
      }
      frame = frame + 1
    }
    return digest
  }
}

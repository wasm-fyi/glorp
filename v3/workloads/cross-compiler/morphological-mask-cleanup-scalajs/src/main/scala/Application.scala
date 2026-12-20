import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
  private val coverage_mask = new Array[Int](4096)
  private val pending_mask = new Array[Int](4096)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var frame = 0
    while (frame < 25) {
      var pixel = 0
      while (pixel < 4096) {
        var x = pixel % 64
        var y = pixel / 64
        var footprint = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47
        var assigned = 0
        if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
          assigned = 1
        }
        if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
          assigned = 1 - assigned
        }
        coverage_mask(pixel) = assigned
        pixel = pixel + 1
      }
      var phase = 0
      while (phase < 4) {
        pixel = 0
        while (pixel < 4096) {
          var count = coverage_mask(pixel)
          if (pixel % 64 > 0) {
            count = count + coverage_mask(pixel - 1)
          }
          if (pixel % 64 < 63) {
            count = count + coverage_mask(pixel + 1)
          }
          if (pixel >= 64) {
            count = count + coverage_mask(pixel - 64)
          }
          if (pixel < 4032) {
            count = count + coverage_mask(pixel + 64)
          }
          var assigned = 0
          if (phase == 0 || phase == 3) {
            if (count == 5) {
              assigned = 1
            }
          } else {
            if (count > 0) {
              assigned = 1
            }
          }
          pending_mask(pixel) = assigned
          pixel = pixel + 1
        }
        pixel = 0
        while (pixel < 4096) {
          coverage_mask(pixel) = pending_mask(pixel)
          pixel = pixel + 1
        }
        phase = phase + 1
      }
      var y = 0
      while (y < 64) {
        var x = 0
        var runs = 0
        var prev = 0
        var pixels = 0
        while (x < 64) {
          var value = coverage_mask(y * 64 + x)
          if (value > prev) {
            runs = runs + 1
          }
          pixels = pixels + value
          prev = value
          x = x + 1
        }
        digest = mix(digest, 65 * runs + pixels)
        y = y + 1
      }
      frame = frame + 1
    }
    return digest
  }
}

import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
  private val texels = new Array[Int](4096)
  private val mip_one = new Array[Int](1024)
  private val mip_two = new Array[Int](256)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var mip_case = 0
    while (mip_case < 28) {
      var pos = 0
      while (pos < 4096) {
        var x = pos % 64
        var y = pos / 64
        texels(pos) = (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256
        pos = pos + 1
      }
      pos = 0
      while (pos < 1024) {
        var base = (pos / 32) * 128 + (pos % 32) * 2
        mip_one(pos) = (texels(base) + texels(base + 1) + texels(base + 64) + texels(base + 65) + 2) / 4
        pos = pos + 1
      }
      pos = 0
      while (pos < 256) {
        var base = (pos / 16) * 64 + (pos % 16) * 2
        mip_two(pos) = (mip_one(base) + mip_one(base + 1) + mip_one(base + 32) + mip_one(base + 33) + 2) / 4
        pos = pos + 1
      }
      var sample = 0
      while (sample < 8192) {
        var x_fp = (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096
        var y_fp = (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096
        var level = (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3
        var band = 64
        if (level == 1) {
          band = 32
        } else if (level == 2) {
          band = 16
        }
        var scale = 64 / band
        x_fp = x_fp / scale
        y_fp = y_fp / scale
        var x = x_fp / 64
        var y = y_fp / 64
        var xf = x_fp % 64
        var yf = y_fp % 64
        var r = (x + 1) % band
        var b = (y + 1) % band
        var a00 = 0
        var a01 = 0
        var a10 = 0
        var a11 = 0
        if (level == 0) {
          a00 = texels(y * band + x)
          a01 = texels(y * band + r)
          a10 = texels(b * band + x)
          a11 = texels(b * band + r)
        } else if (level == 1) {
          a00 = mip_one(y * band + x)
          a01 = mip_one(y * band + r)
          a10 = mip_one(b * band + x)
          a11 = mip_one(b * band + r)
        } else {
          a00 = mip_two(y * band + x)
          a01 = mip_two(y * band + r)
          a10 = mip_two(b * band + x)
          a11 = mip_two(b * band + r)
        }
        var top = a00 * (64 - xf) + a01 * xf
        var bottom = a10 * (64 - xf) + a11 * xf
        var value = (top * (64 - yf) + bottom * yf + 2048) / 4096
        digest = mix(digest, value)
        sample = sample + 1
      }
      mip_case = mip_case + 1
    }
    return digest
  }
}

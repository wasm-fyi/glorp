import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
  private val pixels = new Array[Int](4096)
  private val weights = new Array[Int](512)
  private val group_lo = new Array[Int](16)
  private val group_hi = new Array[Int](16)
  private val palette = new Array[Int](16)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var frame = 0
    while (frame < 28) {
      var index = 0
      while (index < 512) {
        weights(index) = 0
        index = index + 1
      }
      index = 0
      while (index < 4096) {
        var x = index % 64
        var y = index / 64
        var r = (x / 9 + y / 15 + frame * 31 + index % 5) % 8
        var g = (y / 6 + x / 11 + frame * 17 + index % 7) % 8
        var b = (x / 11 + y / 13 + frame * 13 + index % 3) % 8
        var packed = r * 64 + g * 8 + b
        pixels(index) = packed
        weights(packed) = weights(packed) + 1
        index = index + 1
      }
      group_lo(0) = 0
      group_hi(0) = 511
      var groups = 1
      while (groups < 16) {
        var selected = 0
        var best = 0
        var group_id = 0
        while (group_id < groups) {
          var lo = group_lo(group_id)
          var hi = group_hi(group_id)
          var count = 0
          var color = lo
          while (color <= hi) {
            count = count + weights(color)
            color = color + 1
          }
          var cost = count * (hi - lo)
          if (cost > best) {
            best = cost
            selected = group_id
          }
          group_id = group_id + 1
        }
        var lo = group_lo(selected)
        var hi = group_hi(selected)
        var count = 0
        var color = lo
        while (color <= hi) {
          count = count + weights(color)
          color = color + 1
        }
        color = lo
        var left_count = weights(color)
        while (2 * left_count < count && color < hi - 1) {
          color = color + 1
          left_count = left_count + weights(color)
        }
        group_hi(selected) = color
        group_lo(groups) = color + 1
        group_hi(groups) = hi
        groups = groups + 1
      }
      var group_id = 0
      while (group_id < groups) {
        var color = group_lo(group_id)
        var count = 0
        var sr = 0
        var sg = 0
        var sb = 0
        while (color <= group_hi(group_id)) {
          var weight = weights(color)
          count = count + weight
          sr = sr + weight * (color / 64)
          sg = sg + weight * ((color / 8) % 8)
          sb = sb + weight * (color % 8)
          color = color + 1
        }
        palette(group_id) = 0
        if (count > 0) {
          palette(group_id) = (sr / count) * 64 + (sg / count) * 8 + sb / count
        }
        digest = mix(digest, palette(group_id))
        group_id = group_id + 1
      }
      index = 0
      while (index < 4096) {
        var color = pixels(index)
        var r = color / 64
        var g = (color / 8) % 8
        var b = color % 8
        var distance = 1000
        var nearest = 0
        group_id = 0
        while (group_id < groups) {
          color = palette(group_id)
          var dr = r - color / 64
          var dg = g - (color / 8) % 8
          var db = b - color % 8
          var error_value = dr * dr * 2 + dg * dg * 3 + db * db
          if (error_value < distance) {
            distance = error_value
            nearest = group_id
          }
          group_id = group_id + 1
        }
        digest = mix(digest, nearest)
        index = index + 1
      }
      frame = frame + 1
    }
    return digest
  }
}

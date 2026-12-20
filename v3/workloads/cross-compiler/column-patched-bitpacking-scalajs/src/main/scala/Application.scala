import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
  private val input_values = new Array[Int](2048)
  private val full_width = new Array[Int](33)
  private val packed_bytes = new Array[Int](4096)
  private val patches = new Array[Int](2048)
  private val patch_signatures = new Array[Int](2048)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var page = 0
    while (page < 32) {
      var pos = 0
      while (pos < 2048) {
        var value = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13))
        if ((pos * 31 + page * 13) % 97 < 4) {
          value = value + 5300 + (pos * 131 + page * 173) % 32768
        }
        input_values(pos) = value
        pos = pos + 1
      }
      var block_id = 0
      var used = 0
      var total_width = 0
      var write_index = 0
      var accumulator = 0
      var factor = 1
      while (block_id < 32) {
        var index = block_id * 64
        var width = 0
        var power = 1
        var more = 1
        while (more > 0) {
          var spikes = 0
          var sample = 0
          while (sample < 64) {
            if (input_values(index + sample) >= power) {
              spikes = spikes + 1
            }
            sample = sample + 1
          }
          if (spikes <= 8) {
            more = 0
          } else {
            width = width + 1
            power = power * 2
          }
        }
        full_width(block_id) = power
        total_width = total_width + 64 * width
        var sample = 0
        while (sample < 64) {
          var value = input_values(index + sample)
          accumulator = accumulator + (value % power) * factor
          factor = factor * power
          while (factor >= 256) {
            packed_bytes(write_index) = accumulator % 256
            accumulator = accumulator / 256
            factor = factor / 256
            write_index = write_index + 1
          }
          if (value >= power) {
            patches(used) = value
            patch_signatures(used) = index + sample
            used = used + 1
          }
          sample = sample + 1
        }
        block_id = block_id + 1
      }
      if (factor > 1) {
        packed_bytes(write_index) = accumulator
      }
      digest = mix(digest, total_width)
      digest = mix(digest, used)
      pos = 0
      var next_patch = 0
      var read_index = 0
      accumulator = 0
      factor = 1
      while (pos < 2048) {
        var width_index = pos / 64
        var power = full_width(width_index)
        while (factor < power) {
          accumulator = accumulator + packed_bytes(read_index) * factor
          factor = factor * 256
          read_index = read_index + 1
        }
        var value = accumulator % power
        accumulator = accumulator / power
        factor = factor / power
        if (next_patch < used) {
          if (patch_signatures(next_patch) == pos) {
            value = patches(next_patch)
            next_patch = next_patch + 1
          }
        }
        digest = mix(digest, value)
        pos = pos + 1
      }
      page = page + 1
    }
    return digest
  }
}

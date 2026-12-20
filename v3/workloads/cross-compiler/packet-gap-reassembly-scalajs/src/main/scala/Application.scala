import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
  private val received = new Array[Int](4096)
  private val payload_bytes = new Array[Int](4096)
  private val burst_order = new Array[Int](256)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var stream_id = 0
    while (stream_id < 32) {
      var pos = 0
      while (pos < 4096) {
        received(pos) = 0
        payload_bytes(pos) = 0
        pos = pos + 1
      }
      var item = 0
      while (item < 256) {
        burst_order(item) = (73 * item + stream_id * 31) % 256
        item = item + 1
      }
      item = 0
      var delivered = 0
      var duplicates = 0
      while (item < 256) {
        var fragment = burst_order(item)
        var base = fragment * 16
        var size = 16 + (fragment * 17 + stream_id * 13) % 27
        if (base + size > 4096) {
          size = 4096 - base
        }
        var local_pos = 0
        while (local_pos < size) {
          pos = base + local_pos
          if (received(pos) == 1) {
            duplicates = duplicates + 1
          } else {
            received(pos) = 1
            payload_bytes(pos) = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251
          }
          local_pos = local_pos + 1
        }
        var open_stream = 1
        var flushed = 0
        while (delivered < 4096 && open_stream > 0) {
          if (received(delivered) == 1) {
            digest = mix(digest, payload_bytes(delivered))
            delivered = delivered + 1
            flushed = flushed + 1
          } else {
            open_stream = 0
          }
        }
        digest = mix(digest, flushed)
        item = item + 1
      }
      digest = mix(digest, delivered)
      digest = mix(digest, duplicates)
      stream_id = stream_id + 1
    }
    return digest
  }
}

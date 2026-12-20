import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
  private val recent = new Array[Int](384)
  private val exact = new Array[Int](4096)
  private val hashed = new Array[Int](1024)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var site = 0
    while (site < 30) {
      var pos = 0
      while (pos < 1024) {
        hashed(pos) = 0
        pos = pos + 1
      }
      pos = 0
      while (pos < 4096) {
        exact(pos) = 0
        pos = pos + 1
      }
      var packet = 0
      var predicted = 0
      var duplicate = 0
      var false_positive = 0
      while (packet < 8192) {
        var slot = packet % 384
        if (packet >= 384) {
          var previous_id = recent(slot)
          var a = (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024
          var b = (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024
          var c = (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024
          hashed(a) = hashed(a) - 1
          hashed(b) = hashed(b) - 1
          hashed(c) = hashed(c) - 1
          exact(previous_id) = exact(previous_id) - 1
        }
        var device_id = (packet * 193 + (packet / 17) * 71 + site * 83) % 4096
        if ((packet * 71 + site * 29) % 83 < 34) {
          device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384
        }
        var a = (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024
        var b = (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024
        var c = (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024
        if (hashed(a) > 0 && hashed(b) > 0 && hashed(c) > 0) {
          predicted = predicted + 1
          if (exact(device_id) == 0) {
            false_positive = false_positive + 1
          }
        }
        if (exact(device_id) > 0) {
          duplicate = duplicate + 1
        }
        hashed(a) = hashed(a) + 1
        hashed(b) = hashed(b) + 1
        hashed(c) = hashed(c) + 1
        exact(device_id) = exact(device_id) + 1
        recent(slot) = device_id
        if (packet % 67 == 0) {
          digest = mix(digest, predicted)
          digest = mix(digest, duplicate)
          digest = mix(digest, false_positive)
        }
        packet = packet + 1
      }
      digest = mix(digest, predicted)
      digest = mix(digest, duplicate)
      digest = mix(digest, false_positive)
      site = site + 1
    }
    return digest
  }
}

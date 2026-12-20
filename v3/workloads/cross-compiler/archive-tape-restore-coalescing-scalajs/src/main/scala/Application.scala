import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
  private val bucket_head = new Array[Int](96)
  private val chain_next = new Array[Int](5120)
  private val extent_start = new Array[Int](5120)
  private val extent_blocks = new Array[Int](5120)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var manifest = 0
    while (manifest < 24) {
      var tape = 0
      while (tape < 96) {
        bucket_head(tape) = 0
        tape = tape + 1
      }
      var request = 0
      while (request < 5120) {
        tape = (request * 17 + request / 73 * 29 + manifest * 13) % 96
        extent_start(request) = (request * 31 + request / 5 * 17 + manifest * 47) % 8200
        extent_blocks(request) = 1 + (request * 13 + manifest * 11) % 192
        chain_next(request) = bucket_head(tape)
        bucket_head(tape) = request + 1
        request = request + 1
      }
      tape = 0
      while (tape < 96) {
        var pending = bucket_head(tape)
        var sorted = 0
        while (pending > 0) {
          request = pending - 1
          pending = chain_next(request)
          var previous = 0
          var cursor = sorted
          var insert = 1
          while (cursor > 0 && insert > 0) {
            if (extent_start(cursor - 1) > extent_start(request)) {
              insert = 0
            } else {
              previous = cursor
              cursor = chain_next(cursor - 1)
            }
          }
          chain_next(request) = cursor
          if (previous == 0) {
            sorted = request + 1
          } else {
            chain_next(previous - 1) = request + 1
          }
        }
        var seek = 0
        var blocks = 0
        var reads = 0
        var left = 0
        var right = 0
        var cursor = sorted
        while (cursor > 0) {
          var start = extent_start(cursor - 1)
          var end = start + extent_blocks(cursor - 1)
          if (reads == 0 || start > right + 31 || end - left > 528) {
            if (reads > 0) {
              blocks = blocks + right - left
            }
            if (start > right) {
              seek = seek + start - right
            }
            left = start
            right = end
            reads = reads + 1
          } else if (end > right) {
            right = end
          }
          cursor = chain_next(cursor - 1)
        }
        if (reads > 0) {
          blocks = blocks + right - left
        }
        digest = mix(digest, seek)
        digest = mix(digest, blocks)
        digest = mix(digest, reads)
        tape = tape + 1
      }
      manifest = manifest + 1
    }
    return digest
  }
}

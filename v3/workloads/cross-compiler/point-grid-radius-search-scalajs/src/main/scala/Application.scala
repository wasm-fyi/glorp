import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
  private val buckets = new Array[Int](256)
  private val next_point = new Array[Int](2049)
  private val point_x = new Array[Int](2049)
  private val point_y = new Array[Int](2049)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var survey = 0
    while (survey < 28) {
      var slot = 0
      while (slot < 256) {
        buckets(slot) = 0
        slot = slot + 1
      }
      var entity_id = 1
      while (entity_id <= 2048) {
        var x = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
        var y = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
        slot = (y / 64) * 16 + x / 64
        point_x(entity_id) = x
        point_y(entity_id) = y
        next_point(entity_id) = buckets(slot)
        buckets(slot) = entity_id
        entity_id = entity_id + 1
      }
      var request = 0
      while (request < 160) {
        var x = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
        var y = (request * 193 + (request / 17) * 47 + survey * 53) % 1024
        var radius = 14 + (request * 13 + survey * 17) % 119
        var cutoff = radius * radius
        var closest = cutoff + 1
        var count = 0
        var low_y = 0
        var high_y = 15
        var low_x = 0
        var high_x = 15
        if (x >= radius) {
          low_x = (x - radius) / 64
        }
        if (y >= radius) {
          low_y = (y - radius) / 64
        }
        if (x + radius < 1024) {
          high_x = (x + radius) / 64
        }
        if (y + radius < 1024) {
          high_y = (y + radius) / 64
        }
        var box_y = low_y
        while (box_y <= high_y) {
          var box_x = low_x
          while (box_x <= high_x) {
            entity_id = buckets(16 * box_y + box_x)
            while (entity_id > 0) {
              var dx = x - point_x(entity_id)
              var dy = y - point_y(entity_id)
              var distance = dx * dx + dy * dy
              if (distance <= cutoff) {
                count = count + 1
                if (distance < closest) {
                  closest = distance
                }
              }
              entity_id = next_point(entity_id)
            }
            box_x = box_x + 1
          }
          box_y = box_y + 1
        }
        digest = mix(digest, count)
        digest = mix(digest, closest)
        request = request + 1
      }
      survey = survey + 1
    }
    return digest
  }
}

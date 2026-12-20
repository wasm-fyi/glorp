package main

var buckets [256]int32
var next_point [2049]int32
var point_x [2049]int32
var point_y [2049]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var survey int32 = 0
  for (survey < 28) {
    var slot int32 = 0
    for (slot < 256) {
      buckets[slot] = 0
      slot = slot + 1
    }
    var entity_id int32 = 1
    for (entity_id <= 2048) {
      var x int32 = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024
      var y int32 = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024
      slot = (y / 64) * 16 + x / 64
      point_x[entity_id] = x
      point_y[entity_id] = y
      next_point[entity_id] = buckets[slot]
      buckets[slot] = entity_id
      entity_id = entity_id + 1
    }
    var request int32 = 0
    for (request < 160) {
      var x int32 = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024
      var y int32 = (request * 193 + (request / 17) * 47 + survey * 53) % 1024
      var radius int32 = 14 + (request * 13 + survey * 17) % 119
      var cutoff int32 = radius * radius
      var closest int32 = cutoff + 1
      var count int32 = 0
      var low_y int32 = 0
      var high_y int32 = 15
      var low_x int32 = 0
      var high_x int32 = 15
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
      var box_y int32 = low_y
      for (box_y <= high_y) {
        var box_x int32 = low_x
        for (box_x <= high_x) {
          entity_id = buckets[16 * box_y + box_x]
          for (entity_id > 0) {
            var dx int32 = x - point_x[entity_id]
            var dy int32 = y - point_y[entity_id]
            var distance int32 = dx * dx + dy * dy
            if (distance <= cutoff) {
              count = count + 1
              if (distance < closest) {
                closest = distance
              }
            }
            entity_id = next_point[entity_id]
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

func main() {}

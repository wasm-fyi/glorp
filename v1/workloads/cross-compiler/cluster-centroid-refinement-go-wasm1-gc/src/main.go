package main

var coordinates_x [1024]int32
var coordinates_y [1024]int32
var coordinates_z [1024]int32
var centroid_x [12]int32
var centroid_y [12]int32
var centroid_z [12]int32
var accum_x [12]int32
var accum_y [12]int32
var accum_z [12]int32
var cluster_count [12]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var survey int32 = 0
  for (survey < 22) {
    var point int32 = 0
    for (point < 1024) {
      var motif int32 = (point * 113 + survey * 17) % 12
      coordinates_x[point] = motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97
      coordinates_y[point] = motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113
      coordinates_z[point] = (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107
      point = point + 1
    }
    var cluster int32 = 0
    for (cluster < 12) {
      point = (cluster * 59 + survey * 11) % 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    }
    var iteration int32 = 0
    for (iteration < 14) {
      cluster = 0
      for (cluster < 12) {
        accum_x[cluster] = 0
        accum_y[cluster] = 0
        accum_z[cluster] = 0
        cluster_count[cluster] = 0
        cluster = cluster + 1
      }
      var residual int32 = 0
      point = 0
      for (point < 1024) {
        var x int32 = coordinates_x[point]
        var y int32 = coordinates_y[point]
        var z int32 = coordinates_z[point]
        var best int32 = 1000000
        var winner int32 = 0
        cluster = 0
        for (cluster < 12) {
          var dx int32 = x - centroid_x[cluster]
          var dy int32 = y - centroid_y[cluster]
          var dz int32 = z - centroid_z[cluster]
          var distance int32 = dx * dx + dy * dy + dz * dz
          if (distance < best) {
            best = distance
            winner = cluster
          }
          cluster = cluster + 1
        }
        accum_x[winner] = accum_x[winner] + x
        accum_y[winner] = accum_y[winner] + y
        accum_z[winner] = accum_z[winner] + z
        cluster_count[winner] = cluster_count[winner] + 1
        residual = residual + best
        point = point + 1
      }
      cluster = 0
      for (cluster < 12) {
        var count int32 = cluster_count[cluster]
        if (count > 0) {
          var x_sum int32 = accum_x[cluster]
          var y_sum int32 = accum_y[cluster]
          var z_sum int32 = accum_z[cluster]
          centroid_x[cluster] = x_sum / count
          centroid_y[cluster] = y_sum / count
          centroid_z[cluster] = z_sum / count
        }
        cluster = cluster + 1
      }
      digest = mix(digest, residual)
      iteration = iteration + 1
    }
    cluster = 0
    for (cluster < 12) {
      digest = mix(digest, centroid_x[cluster] * 11 + centroid_y[cluster] * 17 + centroid_z[cluster] * 23)
      digest = mix(digest, cluster_count[cluster])
      cluster = cluster + 1
    }
    survey = survey + 1
  }
  return digest
}

func main() {}

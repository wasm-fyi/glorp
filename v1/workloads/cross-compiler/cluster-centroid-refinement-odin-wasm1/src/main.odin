package main

coordinates_x: [1024]i32
coordinates_y: [1024]i32
coordinates_z: [1024]i32
centroid_x: [12]i32
centroid_y: [12]i32
centroid_z: [12]i32
accum_x: [12]i32
accum_y: [12]i32
accum_z: [12]i32
cluster_count: [12]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  survey: i32 = 0
  for (survey < 22) {
    point: i32 = 0
    for (point < 1024) {
      motif: i32 = (point * 113 + survey * 17) % 12
      coordinates_x[point] = motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97
      coordinates_y[point] = motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113
      coordinates_z[point] = (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107
      point = point + 1
    }
    cluster: i32 = 0
    for (cluster < 12) {
      point = (cluster * 59 + survey * 11) % 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    }
    iteration: i32 = 0
    for (iteration < 14) {
      cluster = 0
      for (cluster < 12) {
        accum_x[cluster] = 0
        accum_y[cluster] = 0
        accum_z[cluster] = 0
        cluster_count[cluster] = 0
        cluster = cluster + 1
      }
      residual: i32 = 0
      point = 0
      for (point < 1024) {
        x: i32 = coordinates_x[point]
        y: i32 = coordinates_y[point]
        z: i32 = coordinates_z[point]
        best: i32 = 1000000
        winner: i32 = 0
        cluster = 0
        for (cluster < 12) {
          dx: i32 = x - centroid_x[cluster]
          dy: i32 = y - centroid_y[cluster]
          dz: i32 = z - centroid_z[cluster]
          distance: i32 = dx * dx + dy * dy + dz * dz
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
        count: i32 = cluster_count[cluster]
        if (count > 0) {
          x_sum: i32 = accum_x[cluster]
          y_sum: i32 = accum_y[cluster]
          z_sum: i32 = accum_z[cluster]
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

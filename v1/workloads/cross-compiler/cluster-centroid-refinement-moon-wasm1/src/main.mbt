// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
///|
pub fn benchmark() -> Int {
  let coordinates_x : FixedArray[Int] = FixedArray::make(1024, 0)
  let coordinates_y : FixedArray[Int] = FixedArray::make(1024, 0)
  let coordinates_z : FixedArray[Int] = FixedArray::make(1024, 0)
  let centroid_x : FixedArray[Int] = FixedArray::make(12, 0)
  let centroid_y : FixedArray[Int] = FixedArray::make(12, 0)
  let centroid_z : FixedArray[Int] = FixedArray::make(12, 0)
  let accum_x : FixedArray[Int] = FixedArray::make(12, 0)
  let accum_y : FixedArray[Int] = FixedArray::make(12, 0)
  let accum_z : FixedArray[Int] = FixedArray::make(12, 0)
  let cluster_count : FixedArray[Int] = FixedArray::make(12, 0)
  let mut digest = 17
  let mut survey = 0
  while (survey < 22) {
    let mut point = 0
    while (point < 1024) {
      let motif = (point * 113 + survey * 17) % 12
      coordinates_x[point] = motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97
      coordinates_y[point] = motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113
      coordinates_z[point] = (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107
      point = point + 1
    }
    let mut cluster = 0
    while (cluster < 12) {
      point = (cluster * 59 + survey * 11) % 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    }
    let mut iteration = 0
    while (iteration < 14) {
      cluster = 0
      while (cluster < 12) {
        accum_x[cluster] = 0
        accum_y[cluster] = 0
        accum_z[cluster] = 0
        cluster_count[cluster] = 0
        cluster = cluster + 1
      }
      let mut residual = 0
      point = 0
      while (point < 1024) {
        let x = coordinates_x[point]
        let y = coordinates_y[point]
        let z = coordinates_z[point]
        let mut best = 1000000
        let mut winner = 0
        cluster = 0
        while (cluster < 12) {
          let dx = x - centroid_x[cluster]
          let dy = y - centroid_y[cluster]
          let dz = z - centroid_z[cluster]
          let distance = dx * dx + dy * dy + dz * dz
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
      while (cluster < 12) {
        let count = cluster_count[cluster]
        if (count > 0) {
          let x_sum = accum_x[cluster]
          let y_sum = accum_y[cluster]
          let z_sum = accum_z[cluster]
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
    while (cluster < 12) {
      digest = mix(digest, centroid_x[cluster] * 11 + centroid_y[cluster] * 17 + centroid_z[cluster] * 23)
      digest = mix(digest, cluster_count[cluster])
      cluster = cluster + 1
    }
    survey = survey + 1
  }
  return digest
}

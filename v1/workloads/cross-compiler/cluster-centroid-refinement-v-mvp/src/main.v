module main

__global (
    coordinates_x []int
    coordinates_y []int
    coordinates_z []int
    centroid_x []int
    centroid_y []int
    centroid_z []int
    accum_x []int
    accum_y []int
    accum_z []int
    cluster_count []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
@[export: 'benchmark']
fn benchmark() int {
    if coordinates_x.len == 0 {
        coordinates_x = []int{len: 1024, init: 0}
    }
    if coordinates_y.len == 0 {
        coordinates_y = []int{len: 1024, init: 0}
    }
    if coordinates_z.len == 0 {
        coordinates_z = []int{len: 1024, init: 0}
    }
    if centroid_x.len == 0 {
        centroid_x = []int{len: 12, init: 0}
    }
    if centroid_y.len == 0 {
        centroid_y = []int{len: 12, init: 0}
    }
    if centroid_z.len == 0 {
        centroid_z = []int{len: 12, init: 0}
    }
    if accum_x.len == 0 {
        accum_x = []int{len: 12, init: 0}
    }
    if accum_y.len == 0 {
        accum_y = []int{len: 12, init: 0}
    }
    if accum_z.len == 0 {
        accum_z = []int{len: 12, init: 0}
    }
    if cluster_count.len == 0 {
        cluster_count = []int{len: 12, init: 0}
    }
  mut digest := 17
  mut survey := 0
  for survey < 22 {
    mut point := 0
    for point < 1024 {
      mut motif := (point * 113 + survey * 17) % 12
      coordinates_x[point] = motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97
      coordinates_y[point] = motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113
      coordinates_z[point] = (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107
      point = point + 1
    }
    mut cluster := 0
    for cluster < 12 {
      point = (cluster * 59 + survey * 11) % 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    }
    mut iteration := 0
    for iteration < 14 {
      cluster = 0
      for cluster < 12 {
        accum_x[cluster] = 0
        accum_y[cluster] = 0
        accum_z[cluster] = 0
        cluster_count[cluster] = 0
        cluster = cluster + 1
      }
      mut residual := 0
      point = 0
      for point < 1024 {
        mut x := coordinates_x[point]
        mut y := coordinates_y[point]
        mut z := coordinates_z[point]
        mut best := 1000000
        mut winner := 0
        cluster = 0
        for cluster < 12 {
          mut dx := x - centroid_x[cluster]
          mut dy := y - centroid_y[cluster]
          mut dz := z - centroid_z[cluster]
          mut distance := dx * dx + dy * dy + dz * dz
          if distance < best {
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
      for cluster < 12 {
        mut count := cluster_count[cluster]
        if count > 0 {
          mut x_sum := accum_x[cluster]
          mut y_sum := accum_y[cluster]
          mut z_sum := accum_z[cluster]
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
    for cluster < 12 {
      digest = mix(digest, centroid_x[cluster] * 11 + centroid_y[cluster] * 17 + centroid_z[cluster] * 23)
      digest = mix(digest, cluster_count[cluster])
      cluster = cluster + 1
    }
    survey = survey + 1
  }
  return digest
}

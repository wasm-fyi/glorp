function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
const coordinates_x = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const coordinates_y = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const coordinates_z = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const centroid_x = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const centroid_y = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const centroid_z = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const accum_x = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const accum_y = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const accum_z = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)
const cluster_count = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)

function __workloadChecksum() {
  let digest = 17
  let survey = 0
  while (survey < 22) {
    let point = 0
    while (point < 1024) {
      let motif = (point * 113 + survey * 17) % 12
      coordinates_x[point] = motif * 31 + (point * 97 + quot(point, 17) * 71 + survey * 13) % 97
      coordinates_y[point] = motif * 23 + (point * 113 + quot(point, 13) * 31 + survey * 37) % 113
      coordinates_z[point] = (motif * 29 + quot(point, 31) * 17) % 200 + (point * 29 + survey * 31) % 107
      point = point + 1
    }
    let cluster = 0
    while (cluster < 12) {
      point = (cluster * 59 + survey * 11) % 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    }
    let iteration = 0
    while (iteration < 14) {
      cluster = 0
      while (cluster < 12) {
        accum_x[cluster] = 0
        accum_y[cluster] = 0
        accum_z[cluster] = 0
        cluster_count[cluster] = 0
        cluster = cluster + 1
      }
      let residual = 0
      point = 0
      while (point < 1024) {
        let x = coordinates_x[point]
        let y = coordinates_y[point]
        let z = coordinates_z[point]
        let best = 1000000
        let winner = 0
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
          centroid_x[cluster] = quot(x_sum, count)
          centroid_y[cluster] = quot(y_sum, count)
          centroid_z[cluster] = quot(z_sum, count)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}

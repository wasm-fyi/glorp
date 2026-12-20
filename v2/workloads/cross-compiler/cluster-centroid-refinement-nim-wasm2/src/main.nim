{.push checks: off.}

var coordinates_x: array[1024, int32]
var coordinates_y: array[1024, int32]
var coordinates_z: array[1024, int32]
var centroid_x: array[12, int32]
var centroid_y: array[12, int32]
var centroid_z: array[12, int32]
var accum_x: array[12, int32]
var accum_y: array[12, int32]
var accum_z: array[12, int32]
var cluster_count: array[12, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var survey: int32 = 0
  while (survey < 22):
    var point: int32 = 0
    while (point < 1024):
      var motif: int32 = (point * 113 + survey * 17) mod 12
      coordinates_x[point] = motif * 31 + (point * 97 + (point div 17) * 71 + survey * 13) mod 97
      coordinates_y[point] = motif * 23 + (point * 113 + (point div 13) * 31 + survey * 37) mod 113
      coordinates_z[point] = (motif * 29 + (point div 31) * 17) mod 200 + (point * 29 + survey * 31) mod 107
      point = point + 1
    var cluster: int32 = 0
    while (cluster < 12):
      point = (cluster * 59 + survey * 11) mod 1024
      centroid_x[cluster] = coordinates_x[point]
      centroid_y[cluster] = coordinates_y[point]
      centroid_z[cluster] = coordinates_z[point]
      cluster = cluster + 1
    var iteration: int32 = 0
    while (iteration < 14):
      zeroMem(addr accum_x[0], sizeof(accum_x))
      zeroMem(addr accum_y[0], sizeof(accum_y))
      zeroMem(addr accum_z[0], sizeof(accum_z))
      zeroMem(addr cluster_count[0], sizeof(cluster_count))
      cluster = 12
      var residual: int32 = 0
      point = 0
      while (point < 1024):
        var x: int32 = coordinates_x[point]
        var y: int32 = coordinates_y[point]
        var z: int32 = coordinates_z[point]
        var best: int32 = 1000000
        var winner: int32 = 0
        cluster = 0
        while (cluster < 12):
          var dx: int32 = x - centroid_x[cluster]
          var dy: int32 = y - centroid_y[cluster]
          var dz: int32 = z - centroid_z[cluster]
          var distance: int32 = dx * dx + dy * dy + dz * dz
          if (distance < best):
            best = distance
            winner = cluster
          cluster = cluster + 1
        accum_x[winner] = accum_x[winner] + x
        accum_y[winner] = accum_y[winner] + y
        accum_z[winner] = accum_z[winner] + z
        cluster_count[winner] = cluster_count[winner] + 1
        residual = residual + best
        point = point + 1
      cluster = 0
      while (cluster < 12):
        var count: int32 = cluster_count[cluster]
        if (count > 0):
          var x_sum: int32 = accum_x[cluster]
          var y_sum: int32 = accum_y[cluster]
          var z_sum: int32 = accum_z[cluster]
          centroid_x[cluster] = x_sum div count
          centroid_y[cluster] = y_sum div count
          centroid_z[cluster] = z_sum div count
        cluster = cluster + 1
      digest = mix(digest, residual)
      iteration = iteration + 1
    cluster = 0
    while (cluster < 12):
      digest = mix(digest, centroid_x[cluster] * 11 + centroid_y[cluster] * 17 + centroid_z[cluster] * 23)
      digest = mix(digest, cluster_count[cluster])
      cluster = cluster + 1
    survey = survey + 1
  return digest

var coordinates_x: [1024]i32 = @splat(0);
var coordinates_y: [1024]i32 = @splat(0);
var coordinates_z: [1024]i32 = @splat(0);
var centroid_x: [12]i32 = @splat(0);
var centroid_y: [12]i32 = @splat(0);
var centroid_z: [12]i32 = @splat(0);
var accum_x: [12]i32 = @splat(0);
var accum_y: [12]i32 = @splat(0);
var accum_z: [12]i32 = @splat(0);
var cluster_count: [12]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var survey: i32 = 0;
  while (survey < 22) {
    var point: i32 = 0;
    while (point < 1024) {
      const motif: i32 = @rem(((point * 113) + (survey * 17)), 12);
      coordinates_x[@intCast(point)] = (motif * 31) + @rem((((point * 97) + (@divTrunc(point, 17) * 71)) + (survey * 13)), 97);
      coordinates_y[@intCast(point)] = (motif * 23) + @rem((((point * 113) + (@divTrunc(point, 13) * 31)) + (survey * 37)), 113);
      coordinates_z[@intCast(point)] = @rem(((motif * 29) + (@divTrunc(point, 31) * 17)), 200) + @rem(((point * 29) + (survey * 31)), 107);
      point = point + 1;
    }
    var cluster: i32 = 0;
    while (cluster < 12) {
      point = @rem(((cluster * 59) + (survey * 11)), 1024);
      centroid_x[@intCast(cluster)] = coordinates_x[@intCast(point)];
      centroid_y[@intCast(cluster)] = coordinates_y[@intCast(point)];
      centroid_z[@intCast(cluster)] = coordinates_z[@intCast(point)];
      cluster = cluster + 1;
    }
    var iteration: i32 = 0;
    while (iteration < 14) {
      cluster = 0;
      while (cluster < 12) {
        accum_x[@intCast(cluster)] = 0;
        accum_y[@intCast(cluster)] = 0;
        accum_z[@intCast(cluster)] = 0;
        cluster_count[@intCast(cluster)] = 0;
        cluster = cluster + 1;
      }
      var residual: i32 = 0;
      point = 0;
      while (point < 1024) {
        const x: i32 = coordinates_x[@intCast(point)];
        const y: i32 = coordinates_y[@intCast(point)];
        const z: i32 = coordinates_z[@intCast(point)];
        var best: i32 = 1000000;
        var winner: i32 = 0;
        cluster = 0;
        while (cluster < 12) {
          const dx: i32 = x - centroid_x[@intCast(cluster)];
          const dy: i32 = y - centroid_y[@intCast(cluster)];
          const dz: i32 = z - centroid_z[@intCast(cluster)];
          const distance: i32 = ((dx * dx) + (dy * dy)) + (dz * dz);
          if (distance < best) {
            best = distance;
            winner = cluster;
          }
          cluster = cluster + 1;
        }
        accum_x[@intCast(winner)] = accum_x[@intCast(winner)] + x;
        accum_y[@intCast(winner)] = accum_y[@intCast(winner)] + y;
        accum_z[@intCast(winner)] = accum_z[@intCast(winner)] + z;
        cluster_count[@intCast(winner)] = cluster_count[@intCast(winner)] + 1;
        residual = residual + best;
        point = point + 1;
      }
      cluster = 0;
      while (cluster < 12) {
        const count: i32 = cluster_count[@intCast(cluster)];
        if (count > 0) {
          const x_sum: i32 = accum_x[@intCast(cluster)];
          const y_sum: i32 = accum_y[@intCast(cluster)];
          const z_sum: i32 = accum_z[@intCast(cluster)];
          centroid_x[@intCast(cluster)] = @divTrunc(x_sum, count);
          centroid_y[@intCast(cluster)] = @divTrunc(y_sum, count);
          centroid_z[@intCast(cluster)] = @divTrunc(z_sum, count);
        }
        cluster = cluster + 1;
      }
      digest = mix(digest, residual);
      iteration = iteration + 1;
    }
    cluster = 0;
    while (cluster < 12) {
      digest = mix(digest, (((centroid_x[@intCast(cluster)] * 11) + (centroid_y[@intCast(cluster)] * 17)) + (centroid_z[@intCast(cluster)] * 23)));
      digest = mix(digest, cluster_count[@intCast(cluster)]);
      cluster = cluster + 1;
    }
    survey = survey + 1;
  }
  return digest;
}

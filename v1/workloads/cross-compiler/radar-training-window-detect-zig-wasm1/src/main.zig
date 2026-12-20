var spectral: [576]i32 = @splat(0);
var prefix_sum: [577]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var sweep: i32 = 0;
  while (sweep < 32) {
    var beam: i32 = 0;
    while (beam < 70) {
      prefix_sum[@intCast(0)] = 0;
      var bucket: i32 = 0;
      while (bucket < 576) {
        var energy: i32 = 12 + @rem((((bucket * 131) + (beam * 71)) + ((@divTrunc(bucket, 17) * sweep) * 13)), 83);
        const peak: i32 = @rem(((beam * 29) + (sweep * 43)), 539) + 15;
        var offset: i32 = bucket - peak;
        if (offset < 0) {
          offset = 0 - offset;
        }
        if (offset < 8) {
          energy = (energy + 340) - (offset * 26);
        }
        if (@rem((((bucket * 19) + (beam * 17)) + (sweep * 13)), 113) < 3) {
          energy = energy + 72;
        }
        spectral[@intCast(bucket)] = energy;
        prefix_sum[@intCast((bucket + 1))] = prefix_sum[@intCast(bucket)] + energy;
        bucket = bucket + 1;
      }
      bucket = 15;
      var in_cluster: i32 = 0;
      var cluster_peak: i32 = 0;
      var cluster_energy: i32 = 0;
      while (bucket < 561) {
        var window_sum: i32 = prefix_sum[@intCast((bucket - 2))] - prefix_sum[@intCast((bucket - 15))];
        window_sum = (window_sum + prefix_sum[@intCast((bucket + 16))]) - prefix_sum[@intCast((bucket + 3))];
        const energy: i32 = spectral[@intCast(bucket)];
        var signal_bin: i32 = 0;
        if ((energy * 26) > (window_sum * 3)) {
          signal_bin = 1;
          if ((in_cluster == 0 or energy > cluster_energy)) {
            cluster_peak = bucket;
            cluster_energy = energy;
          }
          in_cluster = 1;
        }
        if ((signal_bin == 0 and in_cluster == 1)) {
          digest = mix(digest, cluster_peak);
          digest = mix(digest, cluster_energy);
          in_cluster = 0;
        }
        bucket = bucket + 1;
      }
      if (in_cluster == 1) {
        digest = mix(digest, cluster_peak);
        digest = mix(digest, cluster_energy);
      }
      digest = mix(digest, beam);
      beam = beam + 1;
    }
    sweep = sweep + 1;
  }
  return digest;
}

import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
let spectral = Prim.Array_init<Int32>(576, 0);
let prefix_sum = Prim.Array_init<Int32>(577, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var sweep : Int32 = 0;
  while (sweep < 32) {
    var beam : Int32 = 0;
    while (beam < 70) {
      prefix_sum[toIndex(0)] := 0;
      var bucket : Int32 = 0;
      while (bucket < 576) {
        var energy : Int32 = 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83;
        var peak : Int32 = (beam * 29 + sweep * 43) % 539 + 15;
        var offset : Int32 = bucket - peak;
        if (offset < 0) {
          offset := 0 - offset;
        };
        if (offset < 8) {
          energy := energy + 340 - offset * 26;
        };
        if ((bucket * 19 + beam * 17 + sweep * 13) % 113 < 3) {
          energy := energy + 72;
        };
        spectral[toIndex(bucket)] := energy;
        prefix_sum[toIndex(bucket + 1)] := prefix_sum[toIndex(bucket)] + energy;
        bucket := bucket + 1;
      };
      bucket := 15;
      var in_cluster : Int32 = 0;
      var cluster_peak : Int32 = 0;
      var cluster_energy : Int32 = 0;
      while (bucket < 561) {
        var window_sum : Int32 = prefix_sum[toIndex(bucket - 2)] - prefix_sum[toIndex(bucket - 15)];
        window_sum := window_sum + prefix_sum[toIndex(bucket + 16)] - prefix_sum[toIndex(bucket + 3)];
        var energy : Int32 = spectral[toIndex(bucket)];
        var signal_bin : Int32 = 0;
        if (energy * 26 > window_sum * 3) {
          signal_bin := 1;
          if (in_cluster == 0 or energy > cluster_energy) {
            cluster_peak := bucket;
            cluster_energy := energy;
          };
          in_cluster := 1;
        };
        if (signal_bin == 0 and in_cluster == 1) {
          digest := mix(digest, cluster_peak);
          digest := mix(digest, cluster_energy);
          in_cluster := 0;
        };
        bucket := bucket + 1;
      };
      if (in_cluster == 1) {
        digest := mix(digest, cluster_peak);
        digest := mix(digest, cluster_energy);
      };
      digest := mix(digest, beam);
      beam := beam + 1;
    };
    sweep := sweep + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

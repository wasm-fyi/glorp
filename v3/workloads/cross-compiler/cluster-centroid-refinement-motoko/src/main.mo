import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
let coordinates_x = Prim.Array_init<Int32>(1024, 0);
let coordinates_y = Prim.Array_init<Int32>(1024, 0);
let coordinates_z = Prim.Array_init<Int32>(1024, 0);
let centroid_x = Prim.Array_init<Int32>(12, 0);
let centroid_y = Prim.Array_init<Int32>(12, 0);
let centroid_z = Prim.Array_init<Int32>(12, 0);
let accum_x = Prim.Array_init<Int32>(12, 0);
let accum_y = Prim.Array_init<Int32>(12, 0);
let accum_z = Prim.Array_init<Int32>(12, 0);
let cluster_count = Prim.Array_init<Int32>(12, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var survey : Int32 = 0;
  while (survey < 22) {
    var point : Int32 = 0;
    while (point < 1024) {
      var motif : Int32 = (point * 113 + survey * 17) % 12;
      coordinates_x[toIndex(point)] := motif * 31 + (point * 97 + (point / 17) * 71 + survey * 13) % 97;
      coordinates_y[toIndex(point)] := motif * 23 + (point * 113 + (point / 13) * 31 + survey * 37) % 113;
      coordinates_z[toIndex(point)] := (motif * 29 + (point / 31) * 17) % 200 + (point * 29 + survey * 31) % 107;
      point := point + 1;
    };
    var cluster : Int32 = 0;
    while (cluster < 12) {
      point := (cluster * 59 + survey * 11) % 1024;
      centroid_x[toIndex(cluster)] := coordinates_x[toIndex(point)];
      centroid_y[toIndex(cluster)] := coordinates_y[toIndex(point)];
      centroid_z[toIndex(cluster)] := coordinates_z[toIndex(point)];
      cluster := cluster + 1;
    };
    var iteration : Int32 = 0;
    while (iteration < 14) {
      cluster := 0;
      while (cluster < 12) {
        accum_x[toIndex(cluster)] := 0;
        accum_y[toIndex(cluster)] := 0;
        accum_z[toIndex(cluster)] := 0;
        cluster_count[toIndex(cluster)] := 0;
        cluster := cluster + 1;
      };
      var residual : Int32 = 0;
      point := 0;
      while (point < 1024) {
        var x : Int32 = coordinates_x[toIndex(point)];
        var y : Int32 = coordinates_y[toIndex(point)];
        var z : Int32 = coordinates_z[toIndex(point)];
        var best : Int32 = 1000000;
        var winner : Int32 = 0;
        cluster := 0;
        while (cluster < 12) {
          var dx : Int32 = x - centroid_x[toIndex(cluster)];
          var dy : Int32 = y - centroid_y[toIndex(cluster)];
          var dz : Int32 = z - centroid_z[toIndex(cluster)];
          var distance : Int32 = dx * dx + dy * dy + dz * dz;
          if (distance < best) {
            best := distance;
            winner := cluster;
          };
          cluster := cluster + 1;
        };
        accum_x[toIndex(winner)] := accum_x[toIndex(winner)] + x;
        accum_y[toIndex(winner)] := accum_y[toIndex(winner)] + y;
        accum_z[toIndex(winner)] := accum_z[toIndex(winner)] + z;
        cluster_count[toIndex(winner)] := cluster_count[toIndex(winner)] + 1;
        residual := residual + best;
        point := point + 1;
      };
      cluster := 0;
      while (cluster < 12) {
        var count : Int32 = cluster_count[toIndex(cluster)];
        if (count > 0) {
          var x_sum : Int32 = accum_x[toIndex(cluster)];
          var y_sum : Int32 = accum_y[toIndex(cluster)];
          var z_sum : Int32 = accum_z[toIndex(cluster)];
          centroid_x[toIndex(cluster)] := x_sum / count;
          centroid_y[toIndex(cluster)] := y_sum / count;
          centroid_z[toIndex(cluster)] := z_sum / count;
        };
        cluster := cluster + 1;
      };
      digest := mix(digest, residual);
      iteration := iteration + 1;
    };
    cluster := 0;
    while (cluster < 12) {
      digest := mix(digest, centroid_x[toIndex(cluster)] * 11 + centroid_y[toIndex(cluster)] * 17 + centroid_z[toIndex(cluster)] * 23);
      digest := mix(digest, cluster_count[toIndex(cluster)]);
      cluster := cluster + 1;
    };
    survey := survey + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

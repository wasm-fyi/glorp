import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
let buckets = Prim.Array_init<Int32>(256, 0);
let next_point = Prim.Array_init<Int32>(2049, 0);
let point_x = Prim.Array_init<Int32>(2049, 0);
let point_y = Prim.Array_init<Int32>(2049, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var survey : Int32 = 0;
  while (survey < 28) {
    var slot : Int32 = 0;
    while (slot < 256) {
      buckets[toIndex(slot)] := 0;
      slot := slot + 1;
    };
    var entity_id : Int32 = 1;
    while (entity_id <= 2048) {
      var x : Int32 = (entity_id * 109 + (entity_id / 37) * survey * 43 + survey * 71) % 1024;
      var y : Int32 = (entity_id * 157 + (entity_id / 19) * 31 + survey * 37) % 1024;
      slot := (y / 64) * 16 + x / 64;
      point_x[toIndex(entity_id)] := x;
      point_y[toIndex(entity_id)] := y;
      next_point[toIndex(entity_id)] := buckets[toIndex(slot)];
      buckets[toIndex(slot)] := entity_id;
      entity_id := entity_id + 1;
    };
    var request : Int32 = 0;
    while (request < 160) {
      var x : Int32 = (request * 71 + (request / 11) * survey * 37 + survey * 17) % 1024;
      var y : Int32 = (request * 193 + (request / 17) * 47 + survey * 53) % 1024;
      var radius : Int32 = 14 + (request * 13 + survey * 17) % 119;
      var cutoff : Int32 = radius * radius;
      var closest : Int32 = cutoff + 1;
      var count : Int32 = 0;
      var low_y : Int32 = 0;
      var high_y : Int32 = 15;
      var low_x : Int32 = 0;
      var high_x : Int32 = 15;
      if (x >= radius) {
        low_x := (x - radius) / 64;
      };
      if (y >= radius) {
        low_y := (y - radius) / 64;
      };
      if (x + radius < 1024) {
        high_x := (x + radius) / 64;
      };
      if (y + radius < 1024) {
        high_y := (y + radius) / 64;
      };
      var box_y : Int32 = low_y;
      while (box_y <= high_y) {
        var box_x : Int32 = low_x;
        while (box_x <= high_x) {
          entity_id := buckets[toIndex(16 * box_y + box_x)];
          while (entity_id > 0) {
            var dx : Int32 = x - point_x[toIndex(entity_id)];
            var dy : Int32 = y - point_y[toIndex(entity_id)];
            var distance : Int32 = dx * dx + dy * dy;
            if (distance <= cutoff) {
              count := count + 1;
              if (distance < closest) {
                closest := distance;
              };
            };
            entity_id := next_point[toIndex(entity_id)];
          };
          box_x := box_x + 1;
        };
        box_y := box_y + 1;
      };
      digest := mix(digest, count);
      digest := mix(digest, closest);
      request := request + 1;
    };
    survey := survey + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

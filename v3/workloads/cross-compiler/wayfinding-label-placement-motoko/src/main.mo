import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
let occupancy = Prim.Array_init<Int32>(3072, 0);
let weight_map = Prim.Array_init<Int32>(3072, 0);
let feature_x = Prim.Array_init<Int32>(176, 0);
let feature_y = Prim.Array_init<Int32>(176, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var map_tile : Int32 = 0;
  while (map_tile < 18) {
    var pos : Int32 = 0;
    while (pos < 3072) {
      occupancy[toIndex(pos)] := 0;
      var col : Int32 = pos % 64;
      var row : Int32 = pos / 64;
      weight_map[toIndex(pos)] := (col * 17 + row * 29 + map_tile * 47 + (col / 7) * (row / 5) * 13) % 11;
      pos := pos + 1;
    };
    var feature : Int32 = 0;
    while (feature < 176) {
      var x : Int32 = (feature * 73 + (feature / 13) * map_tile * 17 + map_tile * 19) % 64;
      var y : Int32 = (feature * 31 + (feature / 11) * map_tile * 17 + map_tile * 73) % 48;
      if ((feature + map_tile) % 5 < 3) {
        x := 21 + (feature * 97 + map_tile * 17) % 24;
        y := 12 + (feature * 53 + map_tile * 43) % 21;
      };
      feature_x[toIndex(feature)] := x;
      feature_y[toIndex(feature)] := y;
      occupancy[toIndex(y * 64 + x)] := occupancy[toIndex(y * 64 + x)] + 1;
      feature := feature + 1;
    };
    feature := 0;
    while (feature < 176) {
      var width : Int32 = 4 + (feature * 13 + map_tile * 17) % 18;
      var height : Int32 = 2 + (feature * 43 + map_tile * 31) % 5;
      var chosen : Int32 = 8;
      var best_x : Int32 = 0;
      var best_y : Int32 = 0;
      var winning : Int32 = 1000000;
      var anchor : Int32 = 0;
      while (anchor < 8) {
        var left : Int32 = feature_x[toIndex(feature)];
        var top : Int32 = feature_y[toIndex(feature)];
        if (anchor % 4 == 0) {
          left := left + 2;
        } else if (anchor % 4 == 1) {
          left := left - width - 1;
        } else if (anchor % 4 == 2) {
          left := left - width / 2;
        } else {
          left := left - width / 3;
        };
        if (anchor < 4) {
          top := top + 1;
        } else {
          top := top - height - 1;
        };
        if (left >= 0 and top >= 0 and left + width <= 64 and top + height <= 48) {
          var score : Int32 = anchor;
          var row : Int32 = 0;
          while (row < height) {
            var col : Int32 = 0;
            while (col < width) {
              pos := (top + row) * 64 + left + col;
              score := score + weight_map[toIndex(pos)] + occupancy[toIndex(pos)] * 31;
              col := col + 1;
            };
            row := row + 1;
          };
          if (score < winning) {
            winning := score;
            chosen := anchor;
            best_x := left;
            best_y := top;
          };
        };
        anchor := anchor + 1;
      };
      digest := mix(digest, chosen);
      if (chosen < 8) {
        var row : Int32 = 0;
        while (row < height) {
          var col : Int32 = 0;
          while (col < width) {
            pos := (best_y + row) * 64 + best_x + col;
            occupancy[toIndex(pos)] := occupancy[toIndex(pos)] + 1;
            col := col + 1;
          };
          row := row + 1;
        };
        digest := mix(digest, winning);
        digest := mix(digest, best_y * 64 + best_x);
      };
      feature := feature + 1;
    };
    map_tile := map_tile + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

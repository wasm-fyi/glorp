import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
let voxels = Prim.Array_init<Int32>(13824, 0);
let accessible = Prim.Array_init<Int32>(13824, 0);
let queue = Prim.Array_init<Int32>(13824, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var part : Int32 = 0;
  while (part < 24) {
    var cell : Int32 = 0;
    while (cell < 13824) {
      var x : Int32 = cell % 24;
      var y : Int32 = (cell / 24) % 24;
      var z : Int32 = cell / 576;
      var ax : Int32 = x - 11;
      var ay : Int32 = y - 11;
      var az : Int32 = z - 11;
      var radius : Int32 = ax * ax + ay * ay + az * az;
      var shell : Int32 = 0;
      if (radius >= 31 + part % 11 and radius < 88 + part % 21) {
        shell := 1;
      };
      if ((x * 31 + y * 19 + z * 37 + part * 13) % 97 < 5 and radius < 133) {
        shell := 1;
      };
      if ((x + part) % 7 == 0 and (y + 2 * part) % 5 == 0) {
        shell := 0;
      };
      voxels[toIndex(cell)] := shell;
      accessible[toIndex(cell)] := 0;
      cell := cell + 1;
    };
    var read_index : Int32 = 0;
    var write_index : Int32 = 1;
    accessible[toIndex(0)] := 1;
    queue[toIndex(0)] := 0;
    var sides : Int32 = 0;
    while (read_index < write_index) {
      cell := queue[toIndex(read_index)];
      var x : Int32 = cell % 24;
      var y : Int32 = (cell / 24) % 24;
      var z : Int32 = cell / 576;
      var direction : Int32 = 0;
      while (direction < 6) {
        var neighbor : Int32 = cell;
        if (direction == 0 and x > 0) {
          neighbor := cell - 1;
        } else if (direction == 1 and x < 23) {
          neighbor := cell + 1;
        } else if (direction == 2 and y > 0) {
          neighbor := cell - 24;
        } else if (direction == 3 and y < 23) {
          neighbor := cell + 24;
        } else if (direction == 4 and z > 0) {
          neighbor := cell - 576;
        } else if (direction == 5 and z < 23) {
          neighbor := cell + 576;
        };
        if (voxels[toIndex(neighbor)] == 1) {
          sides := sides + 1;
        } else if (accessible[toIndex(neighbor)] == 0) {
          accessible[toIndex(neighbor)] := 1;
          queue[toIndex(write_index)] := neighbor;
          write_index := write_index + 1;
        };
        direction := direction + 1;
      };
      read_index := read_index + 1;
    };
    var enclosed : Int32 = 0;
    cell := 0;
    while (cell < 13824) {
      if (voxels[toIndex(cell)] == 0 and accessible[toIndex(cell)] == 0) {
        enclosed := enclosed + 1;
      };
      cell := cell + 1;
    };
    digest := mix(digest, sides);
    digest := mix(digest, write_index);
    digest := mix(digest, enclosed);
    part := part + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

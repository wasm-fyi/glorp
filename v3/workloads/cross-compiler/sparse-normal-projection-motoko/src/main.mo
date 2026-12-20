import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
let column_index = Prim.Array_init<Int32>(5120, 0);
let matrix_entry = Prim.Array_init<Int32>(5120, 0);
let row_starts = Prim.Array_init<Int32>(641, 0);
let projection = Prim.Array_init<Int32>(640, 0);
let estimate = Prim.Array_init<Int32>(512, 0);
let gradient = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 18) {
    var row : Int32 = 0;
    var used : Int32 = 0;
    while (row < 640) {
      row_starts[toIndex(row)] := used;
      var count : Int32 = 2 + (row * 19 + frame * 11) % 7;
      var entry : Int32 = 0;
      while (entry < count) {
        column_index[toIndex(used)] := (row * 17 + entry * entry * 23 + frame * 7) % 512;
        matrix_entry[toIndex(used)] := 1 + (row * 13 + entry * 29 + frame) % 11;
        used := used + 1;
        entry := entry + 1;
      };
      projection[toIndex(row)] := 0;
      row := row + 1;
    };
    row_starts[toIndex(640)] := used;
    var column : Int32 = 0;
    while (column < 512) {
      estimate[toIndex(column)] := (column * 97 + frame * 19) % 251;
      gradient[toIndex(column)] := 0;
      column := column + 1;
    };
    var iteration : Int32 = 0;
    while (iteration < 24) {
      row := 0;
      while (row < 640) {
        var entry : Int32 = row_starts[toIndex(row)];
        var end_row : Int32 = row_starts[toIndex(row + 1)];
        var s : Int32 = 0;
        while (entry < end_row) {
          column := column_index[toIndex(entry)];
          s := s + matrix_entry[toIndex(entry)] * estimate[toIndex(column)];
          entry := entry + 1;
        };
        projection[toIndex(row)] := s * (1 + row % 5);
        row := row + 1;
      };
      row := 0;
      while (row < 640) {
        var entry : Int32 = row_starts[toIndex(row)];
        var end_row : Int32 = row_starts[toIndex(row + 1)];
        while (entry < end_row) {
          column := column_index[toIndex(entry)];
          gradient[toIndex(column)] := gradient[toIndex(column)] + matrix_entry[toIndex(entry)] * projection[toIndex(row)];
          entry := entry + 1;
        };
        row := row + 1;
      };
      column := 0;
      while (column < 512) {
        var corrected : Int32 = gradient[toIndex(column)] + 97 * estimate[toIndex(column)];
        estimate[toIndex(column)] := (corrected / 37 + column * 17) % 251;
        gradient[toIndex(column)] := 0;
        column := column + 1;
      };
      iteration := iteration + 1;
    };
    column := 0;
    while (column < 512) {
      digest := mix(digest, estimate[toIndex(column)]);
      column := column + 1;
    };
    row := 0;
    while (row < 640) {
      digest := mix(digest, projection[toIndex(row)]);
      row := row + 1;
    };
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
let left_map = Prim.Array_init<Int32>(3072, 0);
let right_map = Prim.Array_init<Int32>(3072, 0);
let product_map = Prim.Array_init<Int32>(2304, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var run_id : Int32 = 0;
  while (run_id < 18) {
    var pos : Int32 = 0;
    while (pos < 3072) {
      var row : Int32 = pos / 64;
      var col : Int32 = pos % 64;
      left_map[toIndex(pos)] := (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57;
      right_map[toIndex(pos)] := (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57;
      pos := pos + 1;
    };
    pos := 0;
    while (pos < 2304) {
      product_map[toIndex(pos)] := 0;
      pos := pos + 1;
    };
    var block_row : Int32 = 0;
    while (block_row < 48) {
      var block_col : Int32 = 0;
      while (block_col < 48) {
        var block_inner : Int32 = 0;
        while (block_inner < 64) {
          var row : Int32 = block_row;
          while (row < block_row + 8) {
            var col : Int32 = block_col;
            while (col < block_col + 8) {
              var value : Int32 = product_map[toIndex(row * 48 + col)];
              var inner : Int32 = block_inner;
              while (inner < block_inner + 8) {
                value := value + left_map[toIndex(row * 64 + inner)] * right_map[toIndex(col * 64 + inner)];
                inner := inner + 1;
              };
              product_map[toIndex(row * 48 + col)] := value;
              col := col + 1;
            };
            row := row + 1;
          };
          block_inner := block_inner + 8;
        };
        block_col := block_col + 8;
      };
      block_row := block_row + 8;
    };
    var row : Int32 = 0;
    while (row < 48) {
      var col : Int32 = 0;
      var largest : Int32 = 0;
      var accumulated : Int32 = 0;
      while (col < 48) {
        var value : Int32 = product_map[toIndex(row * 48 + col)];
        accumulated := accumulated + value;
        if (value < 0) {
          value := 0 - value;
        };
        if (value > largest) {
          largest := value;
        };
        col := col + 1;
      };
      digest := mix(digest, largest);
      digest := mix(digest, accumulated + 11000000);
      row := row + 1;
    };
    run_id := run_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

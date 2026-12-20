import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
let cost_matrix = Prim.Array_init<Int32>(4225, 0);
let row_potential = Prim.Array_init<Int32>(65, 0);
let col_potential = Prim.Array_init<Int32>(65, 0);
let assignment = Prim.Array_init<Int32>(65, 0);
let predecessor = Prim.Array_init<Int32>(65, 0);
let best_slack = Prim.Array_init<Int32>(65, 0);
let visited = Prim.Array_init<Int32>(65, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var shift_id : Int32 = 0;
  while (shift_id < 22) {
    var row : Int32 = 0;
    while (row <= 64) {
      assignment[toIndex(row)] := 0;
      row_potential[toIndex(row)] := 0;
      col_potential[toIndex(row)] := 0;
      var col : Int32 = 1;
      while (col <= 64) {
        var distance : Int32 = row - col;
        var congestion : Int32 = (row * 19 + col * 31 + shift_id * 13) % 103;
        cost_matrix[toIndex(row * 65 + col)] := distance * distance + congestion + (row * col + shift_id) % 127;
        col := col + 1;
      };
      row := row + 1;
    };
    row := 1;
    while (row <= 64) {
      assignment[toIndex(0)] := row;
      var cursor : Int32 = 0;
      var col : Int32 = 0;
      while (col <= 64) {
        visited[toIndex(col)] := 0;
        best_slack[toIndex(col)] := 1000000;
        col := col + 1;
      };
      var searching : Int32 = 1;
      while (searching > 0) {
        visited[toIndex(cursor)] := 1;
        var candidate_row : Int32 = assignment[toIndex(cursor)];
        var increment : Int32 = 1000000;
        var next_cursor : Int32 = 0;
        col := 1;
        while (col <= 64) {
          if (visited[toIndex(col)] == 0) {
            var reduced : Int32 = cost_matrix[toIndex(candidate_row * 65 + col)] - row_potential[toIndex(candidate_row)] - col_potential[toIndex(col)];
            if (reduced < best_slack[toIndex(col)]) {
              best_slack[toIndex(col)] := reduced;
              predecessor[toIndex(col)] := cursor;
            };
            if (best_slack[toIndex(col)] < increment) {
              increment := best_slack[toIndex(col)];
              next_cursor := col;
            };
          };
          col := col + 1;
        };
        col := 0;
        while (col <= 64) {
          if (visited[toIndex(col)] > 0) {
            var assigned_row : Int32 = assignment[toIndex(col)];
            row_potential[toIndex(assigned_row)] := row_potential[toIndex(assigned_row)] + increment;
            col_potential[toIndex(col)] := col_potential[toIndex(col)] - increment;
          } else {
            best_slack[toIndex(col)] := best_slack[toIndex(col)] - increment;
          };
          col := col + 1;
        };
        cursor := next_cursor;
        if (assignment[toIndex(cursor)] == 0) {
          searching := 0;
        };
      };
      while (cursor > 0) {
        var previous_col : Int32 = predecessor[toIndex(cursor)];
        assignment[toIndex(cursor)] := assignment[toIndex(previous_col)];
        cursor := previous_col;
      };
      row := row + 1;
    };
    var col : Int32 = 1;
    var total : Int32 = 0;
    while (col <= 64) {
      row := assignment[toIndex(col)];
      total := total + cost_matrix[toIndex(row * 65 + col)];
      col := col + 1;
    };
    digest := mix(digest, total);
    shift_id := shift_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

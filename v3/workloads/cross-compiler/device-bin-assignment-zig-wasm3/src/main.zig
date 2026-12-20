var cost_matrix: [4225]i32 = @splat(0);
var row_potential: [65]i32 = @splat(0);
var col_potential: [65]i32 = @splat(0);
var assignment: [65]i32 = @splat(0);
var predecessor: [65]i32 = @splat(0);
var best_slack: [65]i32 = @splat(0);
var visited: [65]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Solves minimum-cost device-to-dock assignment with successive shortest augmenting paths and dual potentials.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var shift_id: i32 = 0;
  while (shift_id < 22) {
    var row: i32 = 0;
    while (row <= 64) {
      assignment[@intCast(row)] = 0;
      row_potential[@intCast(row)] = 0;
      col_potential[@intCast(row)] = 0;
      var col: i32 = 1;
      while (col <= 64) {
        const distance: i32 = row - col;
        const congestion: i32 = @rem((((row * 19) + (col * 31)) + (shift_id * 13)), 103);
        cost_matrix[@intCast(((row * 65) + col))] = ((distance * distance) + congestion) + @rem(((row * col) + shift_id), 127);
        col = col + 1;
      }
      row = row + 1;
    }
    row = 1;
    while (row <= 64) {
      assignment[@intCast(0)] = row;
      var cursor: i32 = 0;
      var col: i32 = 0;
      while (col <= 64) {
        visited[@intCast(col)] = 0;
        best_slack[@intCast(col)] = 1000000;
        col = col + 1;
      }
      var searching: i32 = 1;
      while (searching > 0) {
        visited[@intCast(cursor)] = 1;
        const candidate_row: i32 = assignment[@intCast(cursor)];
        var increment: i32 = 1000000;
        var next_cursor: i32 = 0;
        col = 1;
        while (col <= 64) {
          if (visited[@intCast(col)] == 0) {
            const reduced: i32 = (cost_matrix[@intCast(((candidate_row * 65) + col))] - row_potential[@intCast(candidate_row)]) - col_potential[@intCast(col)];
            if (reduced < best_slack[@intCast(col)]) {
              best_slack[@intCast(col)] = reduced;
              predecessor[@intCast(col)] = cursor;
            }
            if (best_slack[@intCast(col)] < increment) {
              increment = best_slack[@intCast(col)];
              next_cursor = col;
            }
          }
          col = col + 1;
        }
        col = 0;
        while (col <= 64) {
          if (visited[@intCast(col)] > 0) {
            const assigned_row: i32 = assignment[@intCast(col)];
            row_potential[@intCast(assigned_row)] = row_potential[@intCast(assigned_row)] + increment;
            col_potential[@intCast(col)] = col_potential[@intCast(col)] - increment;
          } else {
            best_slack[@intCast(col)] = best_slack[@intCast(col)] - increment;
          }
          col = col + 1;
        }
        cursor = next_cursor;
        if (assignment[@intCast(cursor)] == 0) {
          searching = 0;
        }
      }
      while (cursor > 0) {
        const previous_col: i32 = predecessor[@intCast(cursor)];
        assignment[@intCast(cursor)] = assignment[@intCast(previous_col)];
        cursor = previous_col;
      }
      row = row + 1;
    }
    var col: i32 = 1;
    var total: i32 = 0;
    while (col <= 64) {
      row = assignment[@intCast(col)];
      total = total + cost_matrix[@intCast(((row * 65) + col))];
      col = col + 1;
    }
    digest = mix(digest, total);
    shift_id = shift_id + 1;
  }
  return digest;
}

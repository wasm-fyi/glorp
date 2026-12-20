var posting: [6144]i32 = @splat(0);
var block_count: [96]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Updates an inverted posting bitmap and answers offset ranks and selected document positions.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var index_id: i32 = 0;
  while (index_id < 32) {
    var group: i32 = 0;
    var total: i32 = 0;
    while (group < 96) {
      block_count[@intCast(group)] = 0;
      var local_pos: i32 = 0;
      while (local_pos < 64) {
        const doc: i32 = (group * 64) + local_pos;
        var match_id: i32 = 0;
        if (@rem((((doc * 83) + (@divTrunc(doc, 17) * 193)) + (index_id * 71)), 109) < 37) {
          match_id = 1;
        }
        posting[@intCast(doc)] = match_id;
        block_count[@intCast(group)] = block_count[@intCast(group)] + match_id;
        total = total + match_id;
        local_pos = local_pos + 1;
      }
      group = group + 1;
    }
    var query_id: i32 = 0;
    while (query_id < 3072) {
      var doc: i32 = @rem((((query_id * 193) + (@divTrunc(query_id, 71) * 83)) + (index_id * 137)), 6144);
      group = @divTrunc(doc, 64);
      if (@rem(query_id, 4) == 1) {
        const difference: i32 = 1 - (2 * posting[@intCast(doc)]);
        posting[@intCast(doc)] = 1 - posting[@intCast(doc)];
        block_count[@intCast(group)] = block_count[@intCast(group)] + difference;
        total = total + difference;
      } else if (@rem(query_id, 4) == 2) {
        var wanted: i32 = 1 + @rem(((query_id * 181) + (index_id * 173)), total);
        group = 0;
        var advancing: i32 = 1;
        while (advancing > 0) {
          if (wanted > block_count[@intCast(group)]) {
            wanted = wanted - block_count[@intCast(group)];
            group = group + 1;
          } else {
            advancing = 0;
          }
        }
        doc = group * 64;
        while (wanted > 0) {
          wanted = wanted - posting[@intCast(doc)];
          doc = doc + 1;
        }
        digest = mix(digest, (doc - 1));
      } else {
        var earlier: i32 = 0;
        var rank: i32 = 0;
        while (earlier < group) {
          rank = rank + block_count[@intCast(earlier)];
          earlier = earlier + 1;
        }
        var cursor: i32 = group * 64;
        while (cursor < doc) {
          rank = rank + posting[@intCast(cursor)];
          cursor = cursor + 1;
        }
        digest = mix(digest, rank);
      }
      query_id = query_id + 1;
    }
    digest = mix(digest, total);
    index_id = index_id + 1;
  }
  return digest;
}

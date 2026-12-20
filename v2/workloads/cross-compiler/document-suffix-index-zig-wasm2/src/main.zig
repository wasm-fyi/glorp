var trans: [24576]i32 = @splat(0);
var links: [3072]i32 = @splat(0);
var lengths: [3072]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&trans, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var document: i32 = 0;
  while (document < 26) {
    resetWorkingSet();
    var i: i32 = 24576;
    links[@intCast(1)] = 0;
    lengths[@intCast(1)] = 0;
    var used: i32 = 2;
    var last: i32 = 1;
    var pos: i32 = 0;
    while (pos < 1440) {
      const symbol: i32 = @rem((((pos * 31) + (@divTrunc(pos, 13) * 19)) + (document * @rem(pos, 37))), 8);
      const fresh: i32 = used;
      used = used + 1;
      lengths[@intCast(fresh)] = lengths[@intCast(last)] + 1;
      var cursor: i32 = last;
      var updating: i32 = 1;
      while ((cursor > 0 and updating > 0)) {
        const edge: i32 = (8 * cursor) + symbol;
        if (trans[@intCast(edge)] == 0) {
          trans[@intCast(edge)] = fresh;
          cursor = links[@intCast(cursor)];
        } else {
          updating = 0;
        }
      }
      if (cursor == 0) {
        links[@intCast(fresh)] = 1;
      } else {
        const target: i32 = trans[@intCast(((8 * cursor) + symbol))];
        if ((lengths[@intCast(cursor)] + 1) == lengths[@intCast(target)]) {
          links[@intCast(fresh)] = target;
        } else {
          const copy: i32 = used;
          used = used + 1;
          lengths[@intCast(copy)] = lengths[@intCast(cursor)] + 1;
          links[@intCast(copy)] = links[@intCast(target)];
          i = 0;
          while (i < 8) {
            trans[@intCast(((8 * copy) + i))] = trans[@intCast(((8 * target) + i))];
            i = i + 1;
          }
          updating = 1;
          while ((cursor > 0 and updating > 0)) {
            const edge: i32 = (8 * cursor) + symbol;
            if (trans[@intCast(edge)] == target) {
              trans[@intCast(edge)] = copy;
              cursor = links[@intCast(cursor)];
            } else {
              updating = 0;
            }
          }
          links[@intCast(target)] = copy;
          links[@intCast(fresh)] = copy;
        }
      }
      last = fresh;
      pos = pos + 1;
    }
    var query_id: i32 = 0;
    while (query_id < 512) {
      const origin: i32 = @rem(((query_id * 71) + (document * 29)), 1384);
      const size: i32 = 3 + @rem(((query_id * 31) + (document * 21)), 53);
      var state: i32 = 1;
      var matched: i32 = 0;
      while ((matched < size and state > 0)) {
        pos = origin + matched;
        var symbol: i32 = @rem((((pos * 31) + (@divTrunc(pos, 13) * 19)) + (document * @rem(pos, 37))), 8);
        if ((@rem(query_id, 3) == 0 and matched == @divTrunc(size, 2))) {
          symbol = @rem((symbol + 3), 8);
        }
        state = trans[@intCast(((8 * state) + symbol))];
        if (state > 0) {
          matched = matched + 1;
        }
      }
      digest = mix(digest, matched);
      query_id = query_id + 1;
    }
    document = document + 1;
  }
  return digest;
}

var bucket_head: [96]i32 = @splat(0);
var chain_next: [5120]i32 = @splat(0);
var extent_start: [5120]i32 = @splat(0);
var extent_blocks: [5120]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&bucket_head, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var manifest: i32 = 0;
  while (manifest < 24) {
    resetWorkingSet();
    var tape: i32 = 0;
    var request: i32 = 0;
    while (request < 5120) {
      tape = @rem((((request * 17) + (@divTrunc(request, 73) * 29)) + (manifest * 13)), 96);
      extent_start[@intCast(request)] = @rem((((request * 31) + (@divTrunc(request, 5) * 17)) + (manifest * 47)), 8200);
      extent_blocks[@intCast(request)] = 1 + @rem(((request * 13) + (manifest * 11)), 192);
      chain_next[@intCast(request)] = bucket_head[@intCast(tape)];
      bucket_head[@intCast(tape)] = request + 1;
      request = request + 1;
    }
    tape = 0;
    while (tape < 96) {
      var pending: i32 = bucket_head[@intCast(tape)];
      var sorted: i32 = 0;
      while (pending > 0) {
        request = pending - 1;
        pending = chain_next[@intCast(request)];
        var previous: i32 = 0;
        var cursor: i32 = sorted;
        var insert: i32 = 1;
        while ((cursor > 0 and insert > 0)) {
          if (extent_start[@intCast((cursor - 1))] > extent_start[@intCast(request)]) {
            insert = 0;
          } else {
            previous = cursor;
            cursor = chain_next[@intCast((cursor - 1))];
          }
        }
        chain_next[@intCast(request)] = cursor;
        if (previous == 0) {
          sorted = request + 1;
        } else {
          chain_next[@intCast((previous - 1))] = request + 1;
        }
      }
      var seek: i32 = 0;
      var blocks: i32 = 0;
      var reads: i32 = 0;
      var left: i32 = 0;
      var right: i32 = 0;
      var cursor: i32 = sorted;
      while (cursor > 0) {
        const start: i32 = extent_start[@intCast((cursor - 1))];
        const end: i32 = start + extent_blocks[@intCast((cursor - 1))];
        if ((reads == 0 or start > (right + 31) or (end - left) > 528)) {
          if (reads > 0) {
            blocks = (blocks + right) - left;
          }
          if (start > right) {
            seek = (seek + start) - right;
          }
          left = start;
          right = end;
          reads = reads + 1;
        } else if (end > right) {
          right = end;
        }
        cursor = chain_next[@intCast((cursor - 1))];
      }
      if (reads > 0) {
        blocks = (blocks + right) - left;
      }
      digest = mix(digest, seek);
      digest = mix(digest, blocks);
      digest = mix(digest, reads);
      tape = tape + 1;
    }
    manifest = manifest + 1;
  }
  return digest;
}

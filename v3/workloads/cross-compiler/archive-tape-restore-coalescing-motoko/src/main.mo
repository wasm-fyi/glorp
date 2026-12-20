import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
let bucket_head = Prim.Array_init<Int32>(96, 0);
let chain_next = Prim.Array_init<Int32>(5120, 0);
let extent_start = Prim.Array_init<Int32>(5120, 0);
let extent_blocks = Prim.Array_init<Int32>(5120, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var manifest : Int32 = 0;
  while (manifest < 24) {
    var tape : Int32 = 0;
    while (tape < 96) {
      bucket_head[toIndex(tape)] := 0;
      tape := tape + 1;
    };
    var request : Int32 = 0;
    while (request < 5120) {
      tape := (request * 17 + request / 73 * 29 + manifest * 13) % 96;
      extent_start[toIndex(request)] := (request * 31 + request / 5 * 17 + manifest * 47) % 8200;
      extent_blocks[toIndex(request)] := 1 + (request * 13 + manifest * 11) % 192;
      chain_next[toIndex(request)] := bucket_head[toIndex(tape)];
      bucket_head[toIndex(tape)] := request + 1;
      request := request + 1;
    };
    tape := 0;
    while (tape < 96) {
      var pending : Int32 = bucket_head[toIndex(tape)];
      var sorted : Int32 = 0;
      while (pending > 0) {
        request := pending - 1;
        pending := chain_next[toIndex(request)];
        var previous : Int32 = 0;
        var cursor : Int32 = sorted;
        var insert : Int32 = 1;
        while (cursor > 0 and insert > 0) {
          if (extent_start[toIndex(cursor - 1)] > extent_start[toIndex(request)]) {
            insert := 0;
          } else {
            previous := cursor;
            cursor := chain_next[toIndex(cursor - 1)];
          };
        };
        chain_next[toIndex(request)] := cursor;
        if (previous == 0) {
          sorted := request + 1;
        } else {
          chain_next[toIndex(previous - 1)] := request + 1;
        };
      };
      var seek : Int32 = 0;
      var blocks : Int32 = 0;
      var reads : Int32 = 0;
      var left : Int32 = 0;
      var right : Int32 = 0;
      var cursor : Int32 = sorted;
      while (cursor > 0) {
        var start : Int32 = extent_start[toIndex(cursor - 1)];
        var end : Int32 = start + extent_blocks[toIndex(cursor - 1)];
        if (reads == 0 or start > right + 31 or end - left > 528) {
          if (reads > 0) {
            blocks := blocks + right - left;
          };
          if (start > right) {
            seek := seek + start - right;
          };
          left := start;
          right := end;
          reads := reads + 1;
        } else if (end > right) {
          right := end;
        };
        cursor := chain_next[toIndex(cursor - 1)];
      };
      if (reads > 0) {
        blocks := blocks + right - left;
      };
      digest := mix(digest, seek);
      digest := mix(digest, blocks);
      digest := mix(digest, reads);
      tape := tape + 1;
    };
    manifest := manifest + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

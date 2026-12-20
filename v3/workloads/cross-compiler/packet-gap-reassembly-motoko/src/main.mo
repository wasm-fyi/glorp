import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
let received = Prim.Array_init<Int32>(4096, 0);
let payload_bytes = Prim.Array_init<Int32>(4096, 0);
let burst_order = Prim.Array_init<Int32>(256, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var stream_id : Int32 = 0;
  while (stream_id < 32) {
    var pos : Int32 = 0;
    while (pos < 4096) {
      received[toIndex(pos)] := 0;
      payload_bytes[toIndex(pos)] := 0;
      pos := pos + 1;
    };
    var item : Int32 = 0;
    while (item < 256) {
      burst_order[toIndex(item)] := (73 * item + stream_id * 31) % 256;
      item := item + 1;
    };
    item := 0;
    var delivered : Int32 = 0;
    var duplicates : Int32 = 0;
    while (item < 256) {
      var fragment : Int32 = burst_order[toIndex(item)];
      var base : Int32 = fragment * 16;
      var size : Int32 = 16 + (fragment * 17 + stream_id * 13) % 27;
      if (base + size > 4096) {
        size := 4096 - base;
      };
      var local_pos : Int32 = 0;
      while (local_pos < size) {
        pos := base + local_pos;
        if (received[toIndex(pos)] == 1) {
          duplicates := duplicates + 1;
        } else {
          received[toIndex(pos)] := 1;
          payload_bytes[toIndex(pos)] := (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251;
        };
        local_pos := local_pos + 1;
      };
      var open_stream : Int32 = 1;
      var flushed : Int32 = 0;
      while (delivered < 4096 and open_stream > 0) {
        if (received[toIndex(delivered)] == 1) {
          digest := mix(digest, payload_bytes[toIndex(delivered)]);
          delivered := delivered + 1;
          flushed := flushed + 1;
        } else {
          open_stream := 0;
        };
      };
      digest := mix(digest, flushed);
      item := item + 1;
    };
    digest := mix(digest, delivered);
    digest := mix(digest, duplicates);
    stream_id := stream_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
let input_values = Prim.Array_init<Int32>(2048, 0);
let full_width = Prim.Array_init<Int32>(33, 0);
let packed_bytes = Prim.Array_init<Int32>(4096, 0);
let patches = Prim.Array_init<Int32>(2048, 0);
let patch_signatures = Prim.Array_init<Int32>(2048, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var page : Int32 = 0;
  while (page < 32) {
    var pos : Int32 = 0;
    while (pos < 2048) {
      var value : Int32 = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13));
      if ((pos * 31 + page * 13) % 97 < 4) {
        value := value + 5300 + (pos * 131 + page * 173) % 32768;
      };
      input_values[toIndex(pos)] := value;
      pos := pos + 1;
    };
    var block_id : Int32 = 0;
    var used : Int32 = 0;
    var total_width : Int32 = 0;
    var write_index : Int32 = 0;
    var accumulator : Int32 = 0;
    var factor : Int32 = 1;
    while (block_id < 32) {
      var index : Int32 = block_id * 64;
      var width : Int32 = 0;
      var power : Int32 = 1;
      var more : Int32 = 1;
      while (more > 0) {
        var spikes : Int32 = 0;
        var sample : Int32 = 0;
        while (sample < 64) {
          if (input_values[toIndex(index + sample)] >= power) {
            spikes := spikes + 1;
          };
          sample := sample + 1;
        };
        if (spikes <= 8) {
          more := 0;
        } else {
          width := width + 1;
          power := power * 2;
        };
      };
      full_width[toIndex(block_id)] := power;
      total_width := total_width + 64 * width;
      var sample : Int32 = 0;
      while (sample < 64) {
        var value : Int32 = input_values[toIndex(index + sample)];
        accumulator := accumulator + (value % power) * factor;
        factor := factor * power;
        while (factor >= 256) {
          packed_bytes[toIndex(write_index)] := accumulator % 256;
          accumulator := accumulator / 256;
          factor := factor / 256;
          write_index := write_index + 1;
        };
        if (value >= power) {
          patches[toIndex(used)] := value;
          patch_signatures[toIndex(used)] := index + sample;
          used := used + 1;
        };
        sample := sample + 1;
      };
      block_id := block_id + 1;
    };
    if (factor > 1) {
      packed_bytes[toIndex(write_index)] := accumulator;
    };
    digest := mix(digest, total_width);
    digest := mix(digest, used);
    pos := 0;
    var next_patch : Int32 = 0;
    var read_index : Int32 = 0;
    accumulator := 0;
    factor := 1;
    while (pos < 2048) {
      var width_index : Int32 = pos / 64;
      var power : Int32 = full_width[toIndex(width_index)];
      while (factor < power) {
        accumulator := accumulator + packed_bytes[toIndex(read_index)] * factor;
        factor := factor * 256;
        read_index := read_index + 1;
      };
      var value : Int32 = accumulator % power;
      accumulator := accumulator / power;
      factor := factor / power;
      if (next_patch < used) {
        if (patch_signatures[toIndex(next_patch)] == pos) {
          value := patches[toIndex(next_patch)];
          next_patch := next_patch + 1;
        };
      };
      digest := mix(digest, value);
      pos := pos + 1;
    };
    page := page + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());

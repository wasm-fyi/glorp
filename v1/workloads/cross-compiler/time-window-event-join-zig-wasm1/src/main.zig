var timestamps: [3072]i32 = @splat(0);
var codes: [3072]i32 = @splat(0);
var amounts: [3072]i32 = @splat(0);
var active: [96]i32 = @splat(0);
var total_value: [96]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scenario: i32 = 0;
  while (scenario < 35) {
    var key: i32 = 0;
    while (key < 96) {
      active[@intCast(key)] = 0;
      total_value[@intCast(key)] = 0;
      key = key + 1;
    }
    var sensor_time: i32 = 0;
    var item: i32 = 0;
    while (item < 3072) {
      sensor_time = sensor_time + @rem((((item * 17) + (scenario * 23)) + (@divTrunc(item, 19) * 31)), 9);
      timestamps[@intCast(item)] = sensor_time;
      codes[@intCast(item)] = @rem((((item * 119) + (scenario * 61)) + (@divTrunc(item, 13) * 31)), 96);
      amounts[@intCast(item)] = 2 + @rem(((item * 97) + (scenario * 23)), 193);
      item = item + 1;
    }
    var lower: i32 = 0;
    var upper: i32 = 0;
    var query_time: i32 = 0;
    var query_id: i32 = 0;
    while (query_id < 2048) {
      query_time = query_time + @rem((((query_id * 29) + (scenario * 47)) + (@divTrunc(query_id, 17) * 13)), 13);
      const until: i32 = query_time + 15;
      const after: i32 = query_time - 35;
      var adding: i32 = 1;
      while ((upper < 3072 and adding > 0)) {
        if (timestamps[@intCast(upper)] <= until) {
          key = codes[@intCast(upper)];
          active[@intCast(key)] = active[@intCast(key)] + 1;
          total_value[@intCast(key)] = total_value[@intCast(key)] + amounts[@intCast(upper)];
          upper = upper + 1;
        } else {
          adding = 0;
        }
      }
      var removing: i32 = 1;
      while ((lower < upper and removing > 0)) {
        if (timestamps[@intCast(lower)] < after) {
          key = codes[@intCast(lower)];
          active[@intCast(key)] = active[@intCast(key)] - 1;
          total_value[@intCast(key)] = total_value[@intCast(key)] - amounts[@intCast(lower)];
          lower = lower + 1;
        } else {
          removing = 0;
        }
      }
      key = @rem((((query_id * 71) + (@divTrunc(query_id, 9) * 41)) + (scenario * 131)), 96);
      digest = mix(digest, active[@intCast(key)]);
      digest = mix(digest, total_value[@intCast(key)]);
      query_id = query_id + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}

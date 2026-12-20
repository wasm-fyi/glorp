var list_head: [128]i32 = @splat(0);
var list_next: [1025]i32 = @splat(0);
var latency: [1025]i32 = @splat(0);
var energy: [1025]i32 = @splat(0);
var min_energy: [128]i32 = @splat(0);
var accepted: [1025]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scenario: i32 = 0;
  while (scenario < 38) {
    @memset(@as([*]u8, @ptrCast(&list_head))[0..@as(usize, @intCast(128 * 4))], 0);
    var price: i32 = 0;
    while (price < 128) {
      min_energy[@intCast(price)] = 256;
      price = price + 1;
    }
    var item: i32 = 1;
    while (item <= 1024) {
      price = @rem((((item * 47) + (@divTrunc(item, 19) * 31)) + (scenario * 53)), 128);
      latency[@intCast(item)] = @rem((((item * 13) + (@divTrunc(item, 29) * 17)) + (scenario * 79)), 128);
      energy[@intCast(item)] = @rem((((item * 37) + (@divTrunc(item, 11) * 13)) + (scenario * 43)), 256);
      list_next[@intCast(item)] = list_head[@intCast(price)];
      list_head[@intCast(price)] = item;
      accepted[@intCast(item)] = 0;
      item = item + 1;
    }
    price = 0;
    while (price < 128) {
      item = list_head[@intCast(price)];
      while (item > 0) {
        const delay: i32 = latency[@intCast(item)];
        const watts: i32 = energy[@intCast(item)];
        var can_take: i32 = 1;
        var delay_cut: i32 = 0;
        while (delay_cut <= delay) {
          if (min_energy[@intCast(delay_cut)] <= watts) {
            can_take = 0;
          }
          delay_cut = delay_cut + 1;
        }
        var neighbor: i32 = list_head[@intCast(price)];
        while ((neighbor > 0 and can_take > 0)) {
          const friend_delay: i32 = latency[@intCast(neighbor)];
          const friend_watts: i32 = energy[@intCast(neighbor)];
          if ((friend_delay <= delay and friend_watts <= watts)) {
            if ((friend_delay < delay or friend_watts < watts)) {
              can_take = 0;
            }
          }
          neighbor = list_next[@intCast(neighbor)];
        }
        accepted[@intCast(item)] = can_take;
        item = list_next[@intCast(item)];
      }
      item = list_head[@intCast(price)];
      while (item > 0) {
        const delay: i32 = latency[@intCast(item)];
        const watts: i32 = energy[@intCast(item)];
        if (watts < min_energy[@intCast(delay)]) {
          min_energy[@intCast(delay)] = watts;
        }
        item = list_next[@intCast(item)];
      }
      price = price + 1;
    }
    item = 1;
    while (item <= 1024) {
      if (accepted[@intCast(item)] == 1) {
        digest = mix(digest, item);
        digest = mix(digest, ((latency[@intCast(item)] * 256) + energy[@intCast(item)]));
      }
      item = item + 1;
    }
    digest = mix(digest, scenario);
    scenario = scenario + 1;
  }
  return digest;
}

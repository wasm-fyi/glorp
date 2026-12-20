module main;
extern fn void glorp_bulk_fill(void* dst, int value, usz len);
extern fn void glorp_bulk_copy(void* dst, void* source, usz len);

int[128] list_head;
int[1025] list_next;
int[1025] latency;
int[1025] energy;
int[128] min_energy;
int[1025] accepted;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int scenario = 0;
  while (scenario < 38) {
    glorp_bulk_fill(&list_head[0], 0, (usz)(128 * 4));
    int price = 0;
    while (price < 128) {
      min_energy[price] = 256;
      price = price + 1;
    }
    int item = 1;
    while (item <= 1024) {
      price = (item * 47 + (item / 19) * 31 + scenario * 53) % 128;
      latency[item] = (item * 13 + (item / 29) * 17 + scenario * 79) % 128;
      energy[item] = (item * 37 + (item / 11) * 13 + scenario * 43) % 256;
      list_next[item] = list_head[price];
      list_head[price] = item;
      accepted[item] = 0;
      item = item + 1;
    }
    price = 0;
    while (price < 128) {
      item = list_head[price];
      while (item > 0) {
        int delay = latency[item];
        int watts = energy[item];
        int can_take = 1;
        int delay_cut = 0;
        while (delay_cut <= delay) {
          if (min_energy[delay_cut] <= watts) {
            can_take = 0;
          }
          delay_cut = delay_cut + 1;
        }
        int neighbor = list_head[price];
        while (neighbor > 0 && can_take > 0) {
          int friend_delay = latency[neighbor];
          int friend_watts = energy[neighbor];
          if (friend_delay <= delay && friend_watts <= watts) {
            if (friend_delay < delay || friend_watts < watts) {
              can_take = 0;
            }
          }
          neighbor = list_next[neighbor];
        }
        accepted[item] = can_take;
        item = list_next[item];
      }
      item = list_head[price];
      while (item > 0) {
        int delay = latency[item];
        int watts = energy[item];
        if (watts < min_energy[delay]) {
          min_energy[delay] = watts;
        }
        item = list_next[item];
      }
      price = price + 1;
    }
    item = 1;
    while (item <= 1024) {
      if (accepted[item] == 1) {
        digest = mix(digest, item);
        digest = mix(digest, latency[item] * 256 + energy[item]);
      }
      item = item + 1;
    }
    digest = mix(digest, scenario);
    scenario = scenario + 1;
  }
  return digest;
}

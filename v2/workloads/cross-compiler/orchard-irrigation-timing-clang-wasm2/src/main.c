// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
static int moisture[128];
static int duty[128];
static int flow[128];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(duty, 0, sizeof(duty));
    __builtin_memset(flow, 0, sizeof(flow));
}

int benchmark(void) {
  int digest = 17;
  int weather = 0;
  while (weather < 36) {
    reset_working_set();
    int sector = 0;
    sector = 0;
    while (sector < 128) {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310;
      sector = sector + 1;
    }
    int tick = 0;
    while (tick < 218) {
      sector = 0;
      while (sector < 128) {
        int dry = (17 * sector + 11 * tick + weather * 5) % 14 + 2;
        int rain_amount = (7 * tick + weather * 19) % 89;
        if (rain_amount < 9) {
          dry = dry - 17;
        }
        if (moisture[sector] < 290 && duty[sector] < 5) {
          duty[sector] = duty[sector] + 1;
        } else if (moisture[sector] > 431 && duty[sector] > 0) {
          duty[sector] = duty[sector] - 1;
        }
        int delivered = duty[sector] * (3 + sector % 4);
        flow[sector] = flow[sector] + delivered;
        moisture[sector] = moisture[sector] - dry + delivered;
        sector = sector + 1;
      }
      tick = tick + 1;
    }
    sector = 0;
    while (sector < 128) {
      digest = mix(digest, moisture[sector] + flow[sector] * 3 + duty[sector]);
      sector = sector + 1;
    }
    weather = weather + 1;
  }
  return digest;
}

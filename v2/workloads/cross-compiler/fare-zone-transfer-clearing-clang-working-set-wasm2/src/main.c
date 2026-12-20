// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
static int last_time[1536];
static int last_zone[1536];
static int paid_today[1536];
static int day_of_card[1536];
static int operator_money[12];
int benchmark(void) {
  int digest = 17;
  int trace = 0;
  while (trace < 20) {
    __builtin_memset(day_of_card, -1, (unsigned)1536 * 4);
    __builtin_memset(last_zone, 0, (unsigned)1536 * 4);
    __builtin_memset(paid_today, 0, (unsigned)1536 * 4);
    int card = 0;
    while (card < 1536) {
      last_time[card] = -720;
      card = card + 1;
    }
    int day = 0;
    while (day < 21) {
      __builtin_memset(operator_money, 0, (unsigned)12 * 4);
      int operator = 0;
      while (operator < 12) {
        operator = operator + 1;
      }
      int event = 0;
      int waived = 0;
      while (event < 6144) {
        int minute = event * 15 / 64;
        int timepoint = day * 1440 + minute;
        int region = (trace * 29 + day * 7 + event / 96) % 37;
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536;
        operator = (card * 19 + event / 7 + trace) % 12;
        int zone = (event / 17 + operator * 3 + day * 5) % 8;
        int baseline = 140 + 53 * zone + 7 * (operator % 3);
        int cap = 850 + 45 * (card % 5);
        if (card % 11 < 4) {
          baseline = baseline * 2 / 3;
          cap = cap * 2 / 3;
        }
        if (day_of_card[card] != day) {
          day_of_card[card] = day;
          paid_today[card] = 0;
        }
        int fare = baseline;
        if (timepoint - last_time[card] <= 87) {
          int upgrade = zone - last_zone[card];
          fare = 0;
          if (upgrade > 0) {
            fare = 53 * upgrade;
          }
          if (fare > baseline) {
            fare = baseline;
          }
        }
        if (paid_today[card] + fare > cap) {
          fare = cap - paid_today[card];
        }
        waived = waived + baseline - fare;
        operator_money[operator] = operator_money[operator] + fare;
        paid_today[card] = paid_today[card] + fare;
        last_time[card] = timepoint;
        last_zone[card] = zone;
        event = event + 1;
      }
      digest = mix(digest, waived);
      operator = 0;
      while (operator < 12) {
        digest = mix(digest, operator_money[operator]);
        operator = operator + 1;
      }
      day = day + 1;
    }
    trace = trace + 1;
  }
  return digest;
}

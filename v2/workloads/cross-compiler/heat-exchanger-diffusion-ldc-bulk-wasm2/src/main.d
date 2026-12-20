module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
private int[2304] temperatures;
private int[2304] next_temperature;
private int[2304] conductivity;
extern(C) int benchmark() {
  int digest = 17;
  int experiment = 0;
  while (experiment < 18) {
    int cell = 0;
    while (cell < 2304) {
      int x = cell % 48;
      int y = cell / 48;
      temperatures[cell] = 1150 + (x * 19 + y * 31 + experiment * 37) % 630;
      conductivity[cell] = 1 + ((x / 7) * (y / 5) + experiment) % 4;
      cell = cell + 1;
    }
    int tick = 0;
    while (tick < 32) {
      cell = 0;
      while (cell < 2304) {
        int x = cell % 48;
        int y = cell / 48;
        int here = temperatures[cell];
        int update = 0;
        if (x > 0) {
          int conduct = conductivity[cell] + conductivity[cell - 1];
          update = update + conduct * (temperatures[cell - 1] - here);
        } else {
          update = update + 3 * (500 - here);
        }
        if (x < 47) {
          int conduct = conductivity[cell] + conductivity[cell + 1];
          update = update + conduct * (temperatures[cell + 1] - here);
        } else {
          update = update + 3 * (800 - here);
        }
        if (y > 0) {
          int conduct = conductivity[cell] + conductivity[cell - 48];
          update = update + conduct * (temperatures[cell - 48] - here);
        } else {
          update = update + 2 * (3200 + (tick * experiment + x * 31) % 440 - here);
        }
        if (y < 47) {
          int conduct = conductivity[cell] + conductivity[cell + 48];
          update = update + conduct * (temperatures[cell + 48] - here);
        } else {
          update = update + 2 * (2940 + (x * experiment + tick * 17) % 390 - here);
        }
        next_temperature[cell] = here + update / 40;
        cell = cell + 1;
      }
      glorp_bulk_copy(&temperatures[0], &next_temperature[0], cast(size_t)(2304 * 4));
      cell = 2304;
      tick = tick + 1;
    }
    cell = 0;
    while (cell < 2304) {
      digest = mix(digest, temperatures[cell]);
      cell = cell + 1;
    }
    experiment = experiment + 1;
  }
  return digest;
}

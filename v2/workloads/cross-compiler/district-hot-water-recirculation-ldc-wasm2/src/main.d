module workload;

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
private int[192] supply;
private int[192] return_water;
private int[192] demand;
pragma(inline, false) private void resetWorkingSet() {
}

extern(C) int benchmark() {
  int digest = 17;
  int weather = 0;
  while (weather < 30) {
    resetWorkingSet();
    int node = 0;
    while (node < 192) {
      supply[node] = 0;
      return_water[node] = 0;
      node = node + 1;
    }
    node = 0;
    while (node < 192) {
      supply[node] = 520 + (13 * node + 31 * weather) % 270;
      demand[node] = 8 + (11 * node + 5 * (weather / 3)) % 83;
      node = node + 1;
    }
    int sweep = 0;
    while (sweep < 22) {
      node = 0;
      while (node < 192) {
        int inlet = supply[(node + 191) % 192];
        int outlet = (3 * supply[node] + inlet + 4 * (780 - demand[node])) / 8;
        return_water[node] = (3 * outlet + return_water[(node + 1) % 192]) / 4;
        supply[node] = outlet;
        node = node + 1;
      }
      sweep = sweep + 1;
    }
    node = 0;
    while (node < 192) {
      digest = mix(digest, supply[node] - return_water[node] + 900);
      node = node + 1;
    }
    weather = weather + 1;
  }
  return digest;
}

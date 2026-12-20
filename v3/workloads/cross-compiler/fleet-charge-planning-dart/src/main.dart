// Fold benchmark outputs in the same order as the independent model.
int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
final energy = List<int>.filled(192, 0);
final price = List<int>.filled(193, 0);
final cheaper = List<int>.filled(193, 0);
final station_stack = List<int>.filled(193, 0);

int benchmark() {
  var digest = 17;
  var route = 0;
  while (route < 32) {
    var i = 0;
    var capacity = 30 + route % 11;
    while (i < 192) {
      energy[i] = 2 + (i * 17 + route * 11 + (i ~/ 9) * 23) % 13;
      price[i] = 3 + (i * 31 + route * 23 + (i ~/ 11) * 17) % 113;
      i = i + 1;
    }
    price[192] = 0;
    station_stack[0] = 192;
    var used = 1;
    i = 192;
    while (i > 0) {
      i = i - 1;
      var dropping = 1;
      while (used > 0 && dropping > 0) {
        var ahead = station_stack[used - 1];
        if (price[ahead] >= price[i]) {
          used = used - 1;
        } else {
          dropping = 0;
        }
      }
      cheaper[i] = station_stack[used - 1];
      station_stack[used] = i;
      used = used + 1;
    }
    var stored = 0;
    var expense = 0;
    i = 0;
    while (i < 192) {
      var desired = 0;
      var j = i;
      while (j < cheaper[i] && desired < capacity) {
        desired = desired + energy[j];
        j = j + 1;
      }
      if (desired > capacity) {
        desired = capacity;
      }
      if (desired > stored) {
        expense = expense + (desired - stored) * price[i];
        stored = desired;
      }
      stored = stored - energy[i];
      i = i + 1;
    }
    digest = mix(digest, expense);
    route = route + 1;
  }
  return digest;
}
void main() { print(benchmark()); }

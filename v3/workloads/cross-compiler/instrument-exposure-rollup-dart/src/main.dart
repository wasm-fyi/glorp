// Fold benchmark outputs in the same order as the independent model.
int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
final luminance = List<int>.filled(20480, 0);
final usable = List<int>.filled(20480, 0);
final tile_exposure = List<int>.filled(80, 0);
final tile_saturation = List<int>.filled(80, 0);

int benchmark() {
  var digest = 17;
  var frame = 0;
  while (frame < 18) {
    var i = 0;
    while (i < 20480) {
      var x = i % 160;
      var y = i ~/ 160;
      luminance[i] = (x * 31 + y * 19 + x * y * 13 + (x ~/ 17) * frame * 47) % 1024;
      var mask_value = 1;
      if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
        mask_value = 0;
      }
      usable[i] = mask_value;
      i = i + 1;
    }
    i = 0;
    while (i < 80) {
      tile_exposure[i] = 0;
      tile_saturation[i] = 0;
      i = i + 1;
    }
    i = 0;
    while (i < 20480) {
      var x = i % 160;
      var y = i ~/ 160;
      var tile = (x ~/ 16) + 10 * (y ~/ 16);
      var reading = luminance[i];
      tile_exposure[tile] = tile_exposure[tile] + reading * usable[i];
      if (reading >= 984 && usable[i] > 0) {
        tile_saturation[tile] = tile_saturation[tile] + 1;
      }
      i = i + 1;
    }
    i = 0;
    while (i < 80) {
      digest = mix(digest, tile_exposure[i]);
      digest = mix(digest, tile_saturation[i]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
void main() { print(benchmark()); }

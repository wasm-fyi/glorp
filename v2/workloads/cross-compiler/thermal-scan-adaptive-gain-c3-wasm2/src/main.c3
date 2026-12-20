module main;
extern fn void reset_buffer(void* destination, usz length);

int[16] band_exposure;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int frame = 0;
  while (frame < 32) {
    reset_buffer(&band_exposure, 64);
    int band = 16;
    int sample = 0;
    while (sample < 16384) {
      int x = sample % 128;
      int y = sample / 128;
      int raw_peak = (73 * x + 47 * y + 17 * frame + x * y * 3) % 4096;
      int dark = 80 + (11 * x + 5 * frame) % 240;
      int gain = 4 + (x / 8 + frame) % 7;
      int corrected = raw_peak - dark;
      if (corrected < 0) {
        corrected = 0;
      }
      if ((29 * x + 17 * y + 7 * frame) % 119 < 21) {
        corrected = corrected / 4 + 704;
      } else {
        corrected = corrected * gain / 8;
      }
      if (corrected > 4095) {
        corrected = 4095;
      }
      band = x / 8;
      band_exposure[band] = band_exposure[band] + corrected;
      sample = sample + 1;
    }
    band = 0;
    while (band < 16) {
      digest = mix(digest, band_exposure[band]);
      band = band + 1;
    }
    frame = frame + 1;
  }
  return digest;
}

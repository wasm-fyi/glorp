module main;
extern fn void reset_buffer(void* destination, usz length);

int[72] district_energy;
int[72] district_revenue;
int[72] service_class;

// Fold benchmark outputs in the same order as the independent model.
fn int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}
// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
fn int benchmark() @export("benchmark") {
  int digest = 17;
  int billing_day = 0;
  while (billing_day < 24) {
    reset_buffer(&district_energy, 288);
    reset_buffer(&district_revenue, 288);
    reset_buffer(&service_class, 288);
    int district = 0;
    int session = 0;
    while (session < 4096) {
      district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72;
      int delivered = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931;
      int hour = (session * 19 + billing_day * 17) % 24;
      int tariff = 17 + district % 9;
      if (hour >= 16 && hour < 21) {
        tariff = tariff + 11;
      }
      if ((session + billing_day * 7) % 37 == 0) {
        district_revenue[district] = district_revenue[district] - delivered * tariff;
        district_energy[district] = district_energy[district] - delivered;
      } else {
        district_revenue[district] = district_revenue[district] + delivered * tariff;
        district_energy[district] = district_energy[district] + delivered;
        service_class[district] = service_class[district] + 1;
      }
      session = session + 1;
    }
    district = 0;
    while (district < 72) {
      digest = mix(digest, district_energy[district] + 1000000);
      digest = mix(digest, district_revenue[district] + 3000000);
      digest = mix(digest, service_class[district]);
      district = district + 1;
    }
    billing_day = billing_day + 1;
  }
  return digest;
}

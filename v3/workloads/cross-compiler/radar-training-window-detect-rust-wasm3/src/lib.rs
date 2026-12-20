#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut SPECTRAL: [i32; 576] = [0; 576];
static mut PREFIX_SUM: [i32; 577] = [0; 577];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut sweep: i32 = 0;
  while sweep < 32 {
    let mut beam: i32 = 0;
    while beam < 70 {
      PREFIX_SUM[(0) as usize] = 0;
      let mut bucket: i32 = 0;
      while bucket < 576 {
        let mut energy: i32 = 12 + ((((bucket * 131) + (beam * 71)) + (((bucket / 17) * sweep) * 13)) % 83);
        let mut peak: i32 = (((beam * 29) + (sweep * 43)) % 539) + 15;
        let mut offset: i32 = bucket - peak;
        if offset < 0 {
          offset = 0 - offset;
        }
        if offset < 8 {
          energy = (energy + 340) - (offset * 26);
        }
        if ((((bucket * 19) + (beam * 17)) + (sweep * 13)) % 113) < 3 {
          energy = energy + 72;
        }
        SPECTRAL[(bucket) as usize] = energy;
        PREFIX_SUM[(bucket + 1) as usize] = PREFIX_SUM[(bucket) as usize] + energy;
        bucket = bucket + 1;
      }
      bucket = 15;
      let mut in_cluster: i32 = 0;
      let mut cluster_peak: i32 = 0;
      let mut cluster_energy: i32 = 0;
      while bucket < 561 {
        let mut window_sum: i32 = PREFIX_SUM[(bucket - 2) as usize] - PREFIX_SUM[(bucket - 15) as usize];
        window_sum = (window_sum + PREFIX_SUM[(bucket + 16) as usize]) - PREFIX_SUM[(bucket + 3) as usize];
        let mut energy: i32 = SPECTRAL[(bucket) as usize];
        let mut signal_bin: i32 = 0;
        if (energy * 26) > (window_sum * 3) {
          signal_bin = 1;
          if (in_cluster == 0 || energy > cluster_energy) {
            cluster_peak = bucket;
            cluster_energy = energy;
          }
          in_cluster = 1;
        }
        if (signal_bin == 0 && in_cluster == 1) {
          digest = mix(digest, cluster_peak);
          digest = mix(digest, cluster_energy);
          in_cluster = 0;
        }
        bucket = bucket + 1;
      }
      if in_cluster == 1 {
        digest = mix(digest, cluster_peak);
        digest = mix(digest, cluster_energy);
      }
      digest = mix(digest, beam);
      beam = beam + 1;
    }
    sweep = sweep + 1;
  }
  return digest;
}

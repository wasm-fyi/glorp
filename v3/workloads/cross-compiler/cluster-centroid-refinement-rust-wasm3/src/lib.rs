#![no_std]
#![allow(unused_mut, unused_parens)]

extern "C" {
    fn glorp_abort() -> !;
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe { glorp_abort() }
}

static mut COORDINATES_X: [i32; 1024] = [0; 1024];
static mut COORDINATES_Y: [i32; 1024] = [0; 1024];
static mut COORDINATES_Z: [i32; 1024] = [0; 1024];
static mut CENTROID_X: [i32; 12] = [0; 12];
static mut CENTROID_Y: [i32; 12] = [0; 12];
static mut CENTROID_Z: [i32; 12] = [0; 12];
static mut ACCUM_X: [i32; 12] = [0; 12];
static mut ACCUM_Y: [i32; 12] = [0; 12];
static mut ACCUM_Z: [i32; 12] = [0; 12];
static mut CLUSTER_COUNT: [i32; 12] = [0; 12];

// Fold benchmark outputs in the same order as the independent model.
unsafe fn mix(digest: i32, value: i32) -> i32 {
  return ((digest * 31) + value) % 16777213;
}

// Refines three-dimensional point clusters with fixed-point Lloyd iterations and stable empty-cluster handling.
#[no_mangle]
pub unsafe extern "C" fn benchmark() -> i32 {
  let mut digest: i32 = 17;
  let mut survey: i32 = 0;
  while survey < 22 {
    let mut point: i32 = 0;
    while point < 1024 {
      let mut motif: i32 = ((point * 113) + (survey * 17)) % 12;
      COORDINATES_X[(point) as usize] = (motif * 31) + ((((point * 97) + ((point / 17) * 71)) + (survey * 13)) % 97);
      COORDINATES_Y[(point) as usize] = (motif * 23) + ((((point * 113) + ((point / 13) * 31)) + (survey * 37)) % 113);
      COORDINATES_Z[(point) as usize] = (((motif * 29) + ((point / 31) * 17)) % 200) + (((point * 29) + (survey * 31)) % 107);
      point = point + 1;
    }
    let mut cluster: i32 = 0;
    while cluster < 12 {
      point = ((cluster * 59) + (survey * 11)) % 1024;
      CENTROID_X[(cluster) as usize] = COORDINATES_X[(point) as usize];
      CENTROID_Y[(cluster) as usize] = COORDINATES_Y[(point) as usize];
      CENTROID_Z[(cluster) as usize] = COORDINATES_Z[(point) as usize];
      cluster = cluster + 1;
    }
    let mut iteration: i32 = 0;
    while iteration < 14 {
      cluster = 0;
      while cluster < 12 {
        ACCUM_X[(cluster) as usize] = 0;
        ACCUM_Y[(cluster) as usize] = 0;
        ACCUM_Z[(cluster) as usize] = 0;
        CLUSTER_COUNT[(cluster) as usize] = 0;
        cluster = cluster + 1;
      }
      let mut residual: i32 = 0;
      point = 0;
      while point < 1024 {
        let mut x: i32 = COORDINATES_X[(point) as usize];
        let mut y: i32 = COORDINATES_Y[(point) as usize];
        let mut z: i32 = COORDINATES_Z[(point) as usize];
        let mut best: i32 = 1000000;
        let mut winner: i32 = 0;
        cluster = 0;
        while cluster < 12 {
          let mut dx: i32 = x - CENTROID_X[(cluster) as usize];
          let mut dy: i32 = y - CENTROID_Y[(cluster) as usize];
          let mut dz: i32 = z - CENTROID_Z[(cluster) as usize];
          let mut distance: i32 = ((dx * dx) + (dy * dy)) + (dz * dz);
          if distance < best {
            best = distance;
            winner = cluster;
          }
          cluster = cluster + 1;
        }
        ACCUM_X[(winner) as usize] = ACCUM_X[(winner) as usize] + x;
        ACCUM_Y[(winner) as usize] = ACCUM_Y[(winner) as usize] + y;
        ACCUM_Z[(winner) as usize] = ACCUM_Z[(winner) as usize] + z;
        CLUSTER_COUNT[(winner) as usize] = CLUSTER_COUNT[(winner) as usize] + 1;
        residual = residual + best;
        point = point + 1;
      }
      cluster = 0;
      while cluster < 12 {
        let mut count: i32 = CLUSTER_COUNT[(cluster) as usize];
        if count > 0 {
          let mut x_sum: i32 = ACCUM_X[(cluster) as usize];
          let mut y_sum: i32 = ACCUM_Y[(cluster) as usize];
          let mut z_sum: i32 = ACCUM_Z[(cluster) as usize];
          CENTROID_X[(cluster) as usize] = x_sum / count;
          CENTROID_Y[(cluster) as usize] = y_sum / count;
          CENTROID_Z[(cluster) as usize] = z_sum / count;
        }
        cluster = cluster + 1;
      }
      digest = mix(digest, residual);
      iteration = iteration + 1;
    }
    cluster = 0;
    while cluster < 12 {
      digest = mix(digest, (((CENTROID_X[(cluster) as usize] * 11) + (CENTROID_Y[(cluster) as usize] * 17)) + (CENTROID_Z[(cluster) as usize] * 23)));
      digest = mix(digest, CLUSTER_COUNT[(cluster) as usize]);
      cluster = cluster + 1;
    }
    survey = survey + 1;
  }
  return digest;
}

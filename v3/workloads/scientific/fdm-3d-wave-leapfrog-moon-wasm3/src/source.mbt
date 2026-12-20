// Ricker wavelet source and multi-station 3D seismogram recording
fn ricker_wavelet(t : Double, f0 : Double, t0 : Double) -> Double {
  let u = PI * f0 * (t - t0)
  let u2 = u * u
  (1.0 - 2.0 * u2) * fast_exp(-u2)
}

struct ReceiverArray {
  coords : Array[(Int, Int, Int)]
  peak_abs : FixedArray[Double]
  energy_sum : FixedArray[Double]
}

fn new_receivers() -> ReceiverArray {
  let coords : Array[(Int, Int, Int)] = [
    (7, 12, 7),
    (16, 12, 7),
    (12, 7, 7),
    (12, 16, 7),
    (7, 7, 12),
    (16, 16, 12),
    (12, 12, 16),
    (9, 15, 16),
    (15, 9, 16),
    (6, 12, 17),
    (17, 12, 17),
    (12, 12, 6),
  ]
  let n = coords.length()
  {
    coords,
    peak_abs: FixedArray::make(n, 0.0),
    energy_sum: FixedArray::make(n, 0.0),
  }
}

fn record_receivers(g : AcousticGrid3D, rec : ReceiverArray) -> Unit {
  for m = 0; m < rec.coords.length(); m = m + 1 {
    let (i, j, k) = rec.coords[m]
    let pval = g.p[idx3(i, j, k)]
    let ap = pval.abs()
    if ap > rec.peak_abs[m] {
      rec.peak_abs[m] = ap
    }
    rec.energy_sum[m] = rec.energy_sum[m] + pval * pval
  }
}

///|
/// Vorbis I specification Floor-1 dB-to-linear amplitude lookup table (256 entries).
let floor1_from_db_table : FixedArray[Double] = [
  1.0649863e-07, 1.1341951e-07, 1.2079015e-07, 1.2863978e-07,
  1.3699951e-07, 1.4590251e-07, 1.5538408e-07, 1.6548181e-07,
  1.7623575e-07, 1.8768855e-07, 1.9988561e-07, 2.1287530e-07,
  2.2670913e-07, 2.4144197e-07, 2.5713223e-07, 2.7384213e-07,
  2.9163793e-07, 3.1059021e-07, 3.3077411e-07, 3.5226968e-07,
  3.7516214e-07, 3.9954229e-07, 4.2550680e-07, 4.5315863e-07,
  4.8260743e-07, 5.1396998e-07, 5.4737065e-07, 5.8294187e-07,
  6.2082472e-07, 6.6116941e-07, 7.0413592e-07, 7.4989464e-07,
  7.9862701e-07, 8.5052630e-07, 9.0579828e-07, 9.6466216e-07,
  1.0273513e-06, 1.0941144e-06, 1.1652161e-06, 1.2409384e-06,
  1.3215816e-06, 1.4074654e-06, 1.4989305e-06, 1.5963394e-06,
  1.7000785e-06, 1.8105592e-06, 1.9282195e-06, 2.0535261e-06,
  2.1869758e-06, 2.3290978e-06, 2.4804557e-06, 2.6416497e-06,
  2.8133190e-06, 2.9961443e-06, 3.1908506e-06, 3.3982101e-06,
  3.6190449e-06, 3.8542308e-06, 4.1047004e-06, 4.3714470e-06,
  4.6555282e-06, 4.9580707e-06, 5.2802740e-06, 5.6234160e-06,
  5.9888572e-06, 6.3780469e-06, 6.7925283e-06, 7.2339451e-06,
  7.7040476e-06, 8.2047000e-06, 8.7378876e-06, 9.3057248e-06,
  9.9104632e-06, 1.0554501e-05, 1.1240392e-05, 1.1970856e-05,
  1.2748789e-05, 1.3577278e-05, 1.4459606e-05, 1.5399272e-05,
  1.6400004e-05, 1.7465768e-05, 1.8600792e-05, 1.9809576e-05,
  2.1096914e-05, 2.2467911e-05, 2.3928002e-05, 2.5482978e-05,
  2.7139006e-05, 2.8902651e-05, 3.0780908e-05, 3.2781225e-05,
  3.4911534e-05, 3.7180282e-05, 3.9596466e-05, 4.2169667e-05,
  4.4910090e-05, 4.7828601e-05, 5.0936773e-05, 5.4246931e-05,
  5.7772202e-05, 6.1526565e-05, 6.5524908e-05, 6.9783085e-05,
  7.4317983e-05, 7.9147585e-05, 8.4291040e-05, 8.9768747e-05,
  9.5602426e-05, 0.00010181521, 0.00010843174, 0.00011547824,
  0.00012298267, 0.00013097477, 0.00013948625, 0.00014855085,
  0.00015820453, 0.00016848555, 0.00017943469, 0.00019109536,
  0.00020351382, 0.00021673929, 0.00023082423, 0.00024582449,
  0.00026179955, 0.00027881276, 0.00029693158, 0.00031622787,
  0.00033677814, 0.00035866388, 0.00038197188, 0.00040679456,
  0.00043323036, 0.00046138411, 0.00049136745, 0.00052329927,
  0.00055730621, 0.00059352311, 0.00063209358, 0.00067317058,
  0.00071691700, 0.00076350630, 0.00081312324, 0.00086596457,
  0.00092223983, 0.00098217216, 0.0010459992,  0.0011139742,
  0.0011863665,  0.0012634633,  0.0013455702,  0.0014330129,
  0.0015261382,  0.0016253153,  0.0017309374,  0.0018434235,
  0.0019632195,  0.0020908006,  0.0022266726,  0.0023713743,
  0.0025254795,  0.0026895994,  0.0028643847,  0.0030505286,
  0.0032487691,  0.0034598925,  0.0036847358,  0.0039241906,
  0.0041792066,  0.0044507950,  0.0047400328,  0.0050480668,
  0.0053761186,  0.0057254891,  0.0060975636,  0.0064938176,
  0.0069158225,  0.0073652516,  0.0078438871,  0.0083536271,
  0.0088964928,  0.0094746370,  0.010090352,   0.010746080,
  0.011444421,   0.012188144,   0.012980198,   0.013823725,
  0.014722068,   0.015678791,   0.016697687,   0.017782797,
  0.018938423,   0.020169149,   0.021479854,   0.022875735,
  0.024362330,   0.025945531,   0.027631618,   0.029427276,
  0.031339626,   0.033376252,   0.035545228,   0.037855157,
  0.040315199,   0.042935108,   0.045725273,   0.048696758,
  0.051861348,   0.055231591,   0.058820850,   0.062643361,
  0.066714279,   0.071049749,   0.075666962,   0.080584227,
  0.085821044,   0.091398179,   0.097337747,   0.10366330,
  0.11039993,    0.11757434,    0.12521498,    0.13335215,
  0.14201813,    0.15124727,    0.16107617,    0.17154380,
  0.18269168,    0.19456402,    0.20720788,    0.22067342,
  0.23501402,    0.25028656,    0.26655159,    0.28387361,
  0.30232132,    0.32196786,    0.34289114,    0.36517414,
  0.38890521,    0.41417847,    0.44109412,    0.46975890,
  0.50028648,    0.53279791,    0.56742212,    0.60429640,
  0.64356699,    0.68538959,    0.72993007,    0.77736504,
  0.82788260,    0.88168307,    0.93897980,    1.0,
]

///|
pub struct Floor1Config {
  multiplier : Int
  range_bits : Int
  x_list : FixedArray[Int]
  sorted_idx : FixedArray[Int]
  low_neighbor : FixedArray[Int]
  high_neighbor : FixedArray[Int]
  class_dims : FixedArray[Int]
  class_subs : FixedArray[Int]
  class_masterbook : FixedArray[Int]
  partitions : FixedArray[Int]
}

///|
pub fn ilog(v_in : Int) -> Int {
  let mut v = v_in
  let mut ret = 0
  while v > 0 {
    ret = ret + 1
    v = v >> 1
  }
  ret
}

///|
/// Vorbis I render_point(x0, y0, x1, y1, x).
pub fn render_point(x0 : Int, y0 : Int, x1 : Int, y1 : Int, x : Int) -> Int {
  let dy = y1 - y0
  let adx = x1 - x0
  let ady = if dy < 0 { -dy } else { dy }
  let err = ady * (x - x0)
  let off = err / adx
  if dy < 0 { y0 - off } else { y0 + off }
}

///|
/// Vorbis I integer Bresenham line-segment interpolation into spectral floor curve.
pub fn render_line(x0 : Int, y0 : Int, x1 : Int, y1 : Int, floor_out : FixedArray[Double]) -> Unit {
  let dy = y1 - y0
  let adx = x1 - x0
  let mut ady = if dy < 0 { -dy } else { dy }
  let base = dy / adx
  let mut y = y0
  let mut err = 0
  let sy = if dy < 0 { base - 1 } else { base + 1 }
  let abs_base = if base < 0 { -base } else { base }
  ady = ady - abs_base * adx
  let max_n = floor_out.length()
  if x0 < max_n {
    let idx = if y < 0 { 0 } else if y > 255 { 255 } else { y }
    floor_out[x0] = floor1_from_db_table[idx]
  }
  let mut x = x0 + 1
  while x < x1 && x < max_n {
    err = err + ady
    if err >= adx {
      err = err - adx
      y = y + sy
    } else {
      y = y + base
    }
    let idx = if y < 0 { 0 } else if y > 255 { 255 } else { y }
    floor_out[x] = floor1_from_db_table[idx]
    x = x + 1
  }
}

///|
pub fn make_floor1_config(x_coords : Array[Int], partitions : Array[Int]) -> Floor1Config {
  let n = x_coords.length()
  let x_list = FixedArray::make(n, 0)
  let sorted_idx = FixedArray::make(n, 0)
  let low_nb = FixedArray::make(n, 0)
  let high_nb = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    x_list[i] = x_coords[i]
    sorted_idx[i] = i
  }
  // Sort indices by x_list ascending
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      if x_list[sorted_idx[j]] < x_list[sorted_idx[i]] {
        let tmp = sorted_idx[i]
        sorted_idx[i] = sorted_idx[j]
        sorted_idx[j] = tmp
      }
    }
  }
  // Vorbis I low_neighbor / high_neighbor over [0..i-1]
  for i = 2; i < n; i = i + 1 {
    let xi = x_list[i]
    let mut best_lo = -1
    let mut best_lo_x = -1
    let mut best_hi = -1
    let mut best_hi_x = 1000000
    for j = 0; j < i; j = j + 1 {
      let xj = x_list[j]
      if xj < xi && xj > best_lo_x {
        best_lo_x = xj
        best_lo = j
      }
      if xj > xi && xj < best_hi_x {
        best_hi_x = xj
        best_hi = j
      }
    }
    low_nb[i] = best_lo
    high_nb[i] = best_hi
  }
  let p_arr = FixedArray::make(partitions.length(), 0)
  for i = 0; i < partitions.length(); i = i + 1 {
    p_arr[i] = partitions[i]
  }
  {
    multiplier: 2,
    range_bits: 7,
    x_list,
    sorted_idx,
    low_neighbor: low_nb,
    high_neighbor: high_nb,
    class_dims: [3, 4],
    class_subs: [1, 1],
    class_masterbook: [0, 1],
    partitions: p_arr,
  }
}

///|
/// Decode Floor-1 bitstream and synthesize piecewise-linear spectral envelope.
pub fn decode_floor1(
  br : BitReader,
  cfg : Floor1Config,
  books : Array[Codebook],
  floor_out : FixedArray[Double],
) -> Bool {
  let nonzero = br.read_bits(1)
  if nonzero == 0 {
    for i = 0; i < floor_out.length(); i = i + 1 {
      floor_out[i] = 0.0
    }
    return false
  }
  let range = 128 // range for multiplier=2 -> 256 / 2
  let n_pts = cfg.x_list.length()
  let y = FixedArray::make(n_pts, 0)
  let step2_flag = FixedArray::make(n_pts, false)

  y[0] = br.read_bits(cfg.range_bits)
  y[1] = br.read_bits(cfg.range_bits)
  step2_flag[0] = true
  step2_flag[1] = true

  let mut offset = 2
  let n_parts = cfg.partitions.length()
  for p = 0; p < n_parts; p = p + 1 {
    let cls = cfg.partitions[p]
    let cdim = cfg.class_dims[cls]
    let cbits = cfg.class_subs[cls]
    let csub = (1 << cbits) - 1
    let mut cval = 0
    if cbits > 0 {
      cval = br.read_huff(books[cfg.class_masterbook[cls]].tree)
      if cval < 0 { cval = 0 }
    }
    for j = 0; j < cdim; j = j + 1 {
      if offset < n_pts {
        let book_idx = (cval & csub) + 2
        cval = cval >> cbits
        let val = br.read_huff(books[book_idx].tree)
        y[offset] = if val >= 0 { val } else { 0 }
        offset = offset + 1
      }
    }
  }

  // Inverse prediction (Vorbis I §7.2.3 step 2: unwrap wrapped residuals)
  let final_y = FixedArray::make(n_pts, 0)
  final_y[0] = y[0]
  final_y[1] = y[1]
  for i = 2; i < n_pts; i = i + 1 {
    let lo = cfg.low_neighbor[i]
    let hi = cfg.high_neighbor[i]
    let pred = render_point(
      cfg.x_list[lo], final_y[lo],
      cfg.x_list[hi], final_y[hi],
      cfg.x_list[i],
    )
    let val = y[i]
    let highroom = range - pred
    let lowroom = pred
    let room = if highroom < lowroom { highroom * 2 } else { lowroom * 2 }
    if val != 0 {
      step2_flag[lo] = true
      step2_flag[hi] = true
      step2_flag[i] = true
      if val >= room {
        if highroom > lowroom {
          final_y[i] = val - lowroom + pred
        } else {
          final_y[i] = pred - val + highroom - 1
        }
      } else if (val & 1) != 0 {
        final_y[i] = pred - ((val + 1) >> 1)
      } else {
        final_y[i] = pred + (val >> 1)
      }
    } else {
      step2_flag[i] = false
      final_y[i] = pred
    }
  }

  // Curve synthesis over sorted anchor points where step2_flag is set
  let mut hx = 0
  let mut hy = final_y[0] * cfg.multiplier
  let mut lx = 0
  let mut ly = hy
  for k = 1; k < n_pts; k = k + 1 {
    let idx = cfg.sorted_idx[k]
    if step2_flag[idx] {
      hx = cfg.x_list[idx]
      hy = final_y[idx] * cfg.multiplier
      render_line(lx, ly, hx, hy, floor_out)
      lx = hx
      ly = hy
    }
  }
  let max_n = floor_out.length()
  if hx < max_n {
    render_line(hx, hy, max_n, hy, floor_out)
  }
  true
}

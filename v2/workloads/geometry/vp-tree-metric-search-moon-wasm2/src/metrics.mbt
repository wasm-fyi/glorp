pub struct MetricPoint {
  id : Int
  coords : Array[Double]
}

pub type MetricFn = (MetricPoint, MetricPoint) -> Double

/// Spherical geodesic (Haversine) distance on unit sphere S^2: coords = [lat, lon].
pub fn metric_geodesic(a : MetricPoint, b : MetricPoint) -> Double {
  let lat1 = a.coords[0]
  let lon1 = a.coords[1]
  let lat2 = b.coords[0]
  let lon2 = b.coords[1]
  let dlat = lat2 - lat1
  let dlon = lon2 - lon1
  let s1 = @math.sin(0.5 * dlat)
  let s2 = @math.sin(0.5 * dlon)
  let h = s1 * s1 + @math.cos(lat1) * @math.cos(lat2) * s2 * s2
  let clamped = if h > 1.0 { 1.0 } else if h < 0.0 { 0.0 } else { h }
  2.0 * @math.atan2(clamped.sqrt(), (1.0 - clamped).sqrt())
}

/// Poincare disk hyperbolic distance: coords = [x, y] with x^2 + y^2 < 1.
pub fn metric_hyperbolic(a : MetricPoint, b : MetricPoint) -> Double {
  let dx = a.coords[0] - b.coords[0]
  let dy = a.coords[1] - b.coords[1]
  let d2 = dx * dx + dy * dy
  if d2 < 1.0e-22 {
    return 0.0
  }
  let na2 = a.coords[0] * a.coords[0] + a.coords[1] * a.coords[1]
  let nb2 = b.coords[0] * b.coords[0] + b.coords[1] * b.coords[1]
  let denom = (1.0 - na2) * (1.0 - nb2)
  let z = 1.0 + 2.0 * d2 / denom
  // arcosh(z) = ln(z + sqrt(z^2 - 1))
  let sq = if z > 1.0 { (z * z - 1.0).sqrt() } else { 0.0 }
  @math.ln(z + sq)
}

/// Minkowski L_1.5 distance over N-dimensional feature vectors.
pub fn metric_minkowski_15(a : MetricPoint, b : MetricPoint) -> Double {
  let mut acc = 0.0
  let n = a.coords.length()
  for i = 0; i < n; i = i + 1 {
    let d = (a.coords[i] - b.coords[i]).abs()
    if d > 0.0 {
      acc += d * d.sqrt() // d^1.5
    }
  }
  if acc <= 0.0 {
    0.0
  } else {
    @math.pow(acc, 2.0 / 3.0)
  }
}

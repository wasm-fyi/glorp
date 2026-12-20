import types

proc glorpSin(x: float64): float64 {.importc: "sin", cdecl.}
proc glorpCos(x: float64): float64 {.importc: "cos", cdecl.}

const
  Pi = 3.14159265358979323846'f64

proc clampU8(v: float64): uint8 {.inline.} =
  if v <= 0.0: return 0'u8
  if v >= 255.0: return 255'u8
  result = uint8(v + 0.5)

# Synthesizes a 360-degree spherical equirectangular RGBA frame (256x128)
# featuring sky/zenith gradient, ground terrain, horizon skyline, sun disc,
# and spherical lat/lon grid markers.
proc synthesizeErpFrame*(ws: var ErpWorkspace; yawOffset: float64) =
  for y in 0 ..< ErpH:
    # lat in [+pi/2 (north pole) .. -pi/2 (south pole)]
    let v = (float64(y) + 0.5) / float64(ErpH)
    let lat = (0.5 - v) * Pi
    let cosLat = glorpCos(lat)
    let sinLat = glorpSin(lat)

    for x in 0 ..< ErpW:
      let u = (float64(x) + 0.5) / float64(ErpW)
      let lon = (u - 0.5) * (2.0 * Pi) + yawOffset

      var r: float64
      var g: float64
      var b: float64

      if sinLat >= 0.0:
        # Upper hemisphere: horizon haze -> deep zenith sky blue
        let t = sinLat
        r = 165.0 * (1.0 - t) + 28.0 * t
        g = 198.0 * (1.0 - t) + 92.0 * t
        b = 228.0 * (1.0 - t) + 215.0 * t

        # Horizon skyline silhouettes near lat in [0, 0.14]
        let ridge = 0.06 + 0.05 * glorpSin(lon * 5.0) + 0.03 * glorpCos(lon * 11.0)
        if lat < ridge:
          r = 44.0
          g = 52.0
          b = 68.0
      else:
        # Lower hemisphere: ground terrain with radial texture + nadir marker
        let t = -sinLat
        let checker = if ((int(lon * 6.0 / Pi + 12.0) + int(lat * 6.0 / Pi + 12.0)) and 1) == 0: 22.0 else: 0.0
        r = 92.0 * (1.0 - t) + 58.0 * t + checker
        g = 114.0 * (1.0 - t) + 74.0 * t + checker * 0.8
        b = 68.0 * (1.0 - t) + 46.0 * t

      # Solar disc around (lon=0.6, lat=0.45) using spherical angular distance
      let sunCos = sinLat * glorpSin(0.45) + cosLat * glorpCos(0.45) * glorpCos(lon - 0.6)
      if sunCos > 0.96:
        let s = (sunCos - 0.96) / 0.04
        r = r + (255.0 - r) * s
        g = g + (242.0 - g) * s
        b = b + (175.0 - b) * s

      # Spherical meridian & parallel grid lines (only visible at mid-latitudes)
      let lonMod = glorpSin(lon * 6.0)
      let latMod = glorpSin(lat * 6.0)
      if (lonMod > 0.985 or latMod > 0.985) and cosLat > 0.25:
        r = r * 0.72 + 240.0 * 0.28
        g = g * 0.72 + 240.0 * 0.28
        b = b * 0.72 + 240.0 * 0.28

      let idx = (y * ErpW + x) * 4
      ws.erpRgba[idx + 0] = clampU8(r)
      ws.erpRgba[idx + 1] = clampU8(g)
      ws.erpRgba[idx + 2] = clampU8(b)
      ws.erpRgba[idx + 3] = 255'u8

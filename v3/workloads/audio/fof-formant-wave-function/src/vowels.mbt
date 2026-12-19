pub const SAMPLE_RATE : Double = 44100.0
pub const NUM_FORMANTS : Int = 5

pub struct FormantSpec {
  freq : Double
  bw : Double
  amp : Double
  tex_ms : Double
}

pub struct VowelPreset {
  formants : Array[FormantSpec]
}

fn spec(freq : Double, bw : Double, db : Double, tex_ms : Double) -> FormantSpec {
  let amp = @math.pow(10.0, db / 20.0)
  { freq, bw, amp, tex_ms }
}

// Standard CHANT / Rodet 5-formant vowel tables (Soprano & Bass/Tenor)
pub fn get_vowel_preset(is_soprano : Bool, vowel_idx : Int) -> VowelPreset {
  if is_soprano {
    if vowel_idx == 0 {
      // Soprano /a/
      { formants: [
        spec(800.0, 80.0, 0.0, 3.0),
        spec(1150.0, 90.0, -4.0, 2.8),
        spec(2900.0, 120.0, -14.0, 2.4),
        spec(3900.0, 140.0, -18.0, 2.0),
        spec(4950.0, 180.0, -24.0, 1.8),
      ] }
    } else if vowel_idx == 1 {
      // Soprano /e/
      { formants: [
        spec(400.0, 60.0, 0.0, 3.2),
        spec(1600.0, 85.0, -8.0, 2.6),
        spec(2700.0, 110.0, -12.0, 2.2),
        spec(3300.0, 130.0, -16.0, 2.0),
        spec(4950.0, 170.0, -24.0, 1.8),
      ] }
    } else if vowel_idx == 2 {
      // Soprano /i/
      { formants: [
        spec(350.0, 50.0, 0.0, 3.5),
        spec(1700.0, 95.0, -14.0, 2.8),
        spec(2700.0, 115.0, -12.0, 2.3),
        spec(3700.0, 145.0, -16.0, 2.0),
        spec(4950.0, 180.0, -26.0, 1.8),
      ] }
    } else {
      // Soprano /u/
      { formants: [
        spec(325.0, 55.0, 0.0, 3.5),
        spec(700.0, 75.0, -12.0, 3.0),
        spec(2700.0, 110.0, -22.0, 2.4),
        spec(3800.0, 140.0, -26.0, 2.0),
        spec(4950.0, 180.0, -30.0, 1.8),
      ] }
    }
  } else {
    if vowel_idx == 0 {
      // Bass/Tenor /a/
      { formants: [
        spec(600.0, 60.0, 0.0, 3.2),
        spec(1040.0, 70.0, -7.0, 2.9),
        spec(2250.0, 110.0, -9.0, 2.5),
        spec(2450.0, 120.0, -9.0, 2.2),
        spec(2750.0, 130.0, -20.0, 2.0),
      ] }
    } else if vowel_idx == 1 {
      // Bass/Tenor /o/
      { formants: [
        spec(400.0, 45.0, 0.0, 3.4),
        spec(750.0, 70.0, -11.0, 3.0),
        spec(2400.0, 100.0, -21.0, 2.4),
        spec(2600.0, 120.0, -20.0, 2.2),
        spec(2900.0, 130.0, -32.0, 2.0),
      ] }
    } else {
      // Bass/Tenor /e/
      { formants: [
        spec(400.0, 45.0, 0.0, 3.4),
        spec(1620.0, 80.0, -12.0, 2.6),
        spec(2400.0, 100.0, -9.0, 2.3),
        spec(2800.0, 120.0, -12.0, 2.1),
        spec(3100.0, 130.0, -18.0, 1.9),
      ] }
    }
  }
}

pub fn lerp_vowel(a : VowelPreset, b : VowelPreset, mix : Double) -> VowelPreset {
  let out : Array[FormantSpec] = []
  for k = 0; k < NUM_FORMANTS; k = k + 1 {
    let fa = a.formants[k]
    let fb = b.formants[k]
    out.push({
      freq: fa.freq + (fb.freq - fa.freq) * mix,
      bw: fa.bw + (fb.bw - fa.bw) * mix,
      amp: fa.amp + (fb.amp - fa.amp) * mix,
      tex_ms: fa.tex_ms + (fb.tex_ms - fa.tex_ms) * mix,
    })
  }
  { formants: out }
}

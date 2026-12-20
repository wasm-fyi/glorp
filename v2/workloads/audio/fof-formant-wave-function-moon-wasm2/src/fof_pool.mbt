pub struct FofGrain {
  mut age : Int
  max_age : Int
  tex_samples : Int
  mut re : Double
  mut im : Double
  cos_w : Double
  sin_w : Double
  decay : Double
  skirt_fn : (Int, Int) -> Double
  mut next : FofGrain?
}

// Typed-function-reference skirt envelopes:
// 1. Classic Rodet raised-cosine attack skirt: 0.5 * (1 - cos(pi * age / tex))
pub fn skirt_rodet_cosine(age : Int, tex : Int) -> Double {
  if age >= tex {
    1.0
  } else {
    let u = age.to_double() / tex.to_double()
    0.5 * (1.0 - @math.cos(@math.PI * u))
  }
}

// 2. Crisp vocal-fry / bright consonant attack skirt: sin^2(pi/2 * age / tex)
pub fn skirt_bright_onset(age : Int, tex : Int) -> Double {
  if age >= tex {
    1.0
  } else {
    let u = age.to_double() / tex.to_double()
    let s = @math.sin(0.5 * @math.PI * u)
    s * s
  }
}

pub struct FofVoice {
  f0_base : Double
  is_soprano : Bool
  vibrato_hz : Double
  vibrato_depth : Double
  mut phase : Double
  mut head : FofGrain?
  mut active_grains : Int
  mut spawned_total : Int
  mut peak_active : Int
}

pub fn FofVoice::new(
  f0_base : Double,
  is_soprano : Bool,
  vibrato_hz : Double,
  vibrato_depth : Double
) -> FofVoice {
  {
    f0_base,
    is_soprano,
    vibrato_hz,
    vibrato_depth,
    phase: 1.0, // trigger grain burst on sample 0
    head: None,
    active_grains: 0,
    spawned_total: 0,
    peak_active: 0,
  }
}

fn spawn_grain(voice : FofVoice, spec : FormantSpec, use_bright : Bool) -> Unit {
  let omega = 2.0 * @math.PI * spec.freq / SAMPLE_RATE
  let alpha = @math.PI * spec.bw / SAMPLE_RATE
  let decay = @math.exp(-alpha)
  let tex = (spec.tex_ms * 0.001 * SAMPLE_RATE).to_int()
  let safe_tex = if tex < 8 { 8 } else { tex }
  // Truncate grain once exponential envelope falls below ~ -60 dB (6.9 / alpha)
  let raw_life = (6.5 / (alpha + 1.0e-6)).to_int()
  let max_age = if raw_life < safe_tex + 32 {
    safe_tex + 32
  } else if raw_life > 1200 {
    1200
  } else {
    raw_life
  }

  let grain : FofGrain = {
    age: 0,
    max_age,
    tex_samples: safe_tex,
    re: spec.amp,
    im: 0.0,
    cos_w: @math.cos(omega),
    sin_w: @math.sin(omega),
    decay,
    skirt_fn: if use_bright { skirt_bright_onset } else { skirt_rodet_cosine },
    next: voice.head,
  }
  voice.head = Some(grain)
  voice.active_grains = voice.active_grains + 1
  voice.spawned_total = voice.spawned_total + 1
  if voice.active_grains > voice.peak_active {
    voice.peak_active = voice.active_grains
  }
}

// Tail-recursive traversal over GC-linked FofGrain chain for one sample
fn step_grain_list(
  cur : FofGrain?,
  prev : FofGrain?,
  voice : FofVoice,
  acc : Double
) -> Double {
  match cur {
    None => acc
    Some(g) => {
      let env = (g.skirt_fn)(g.age, g.tex_samples)
      let sample_val = env * g.im

      let next_re = g.decay * (g.re * g.cos_w - g.im * g.sin_w)
      let next_im = g.decay * (g.re * g.sin_w + g.im * g.cos_w)
      g.re = next_re
      g.im = next_im
      g.age = g.age + 1

      let nxt = g.next
      if g.age >= g.max_age {
        // Unlink expired grain from GC list
        match prev {
          None => voice.head = nxt
          Some(p) => p.next = nxt
        }
        voice.active_grains = voice.active_grains - 1
        step_grain_list(nxt, prev, voice, acc + sample_val)
      } else {
        step_grain_list(nxt, Some(g), voice, acc + sample_val)
      }
    }
  }
}

pub fn step_voice_sample(
  voice : FofVoice,
  vowel : VowelPreset,
  sample_idx : Int,
  use_bright : Bool
) -> Double {
  let t = sample_idx.to_double() / SAMPLE_RATE
  let vib = 1.0 + voice.vibrato_depth * @math.sin(2.0 * @math.PI * voice.vibrato_hz * t)
  // Micro-jitter perturbation for natural choir shimmer
  let jitter = 1.0 + 0.0012 * @math.sin(2.0 * @math.PI * 19.3 * t)
  let f0 = voice.f0_base * vib * jitter
  voice.phase = voice.phase + f0 / SAMPLE_RATE

  if voice.phase >= 1.0 {
    voice.phase = voice.phase - 1.0
    for k = 0; k < NUM_FORMANTS; k = k + 1 {
      spawn_grain(voice, vowel.formants[k], use_bright)
    }
  }

  step_grain_list(voice.head, None, voice, 0.0)
}

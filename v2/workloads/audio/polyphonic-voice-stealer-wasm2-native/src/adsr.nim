type
  EnvStage* = enum
    esIdle
    esAttack
    esDecay
    esSustain
    esRelease

  AdsrParams* = object
    attackStep*: float32
    decayCoef*: float32
    sustainLevel*: float32
    releaseCoef*: float32

  AdsrEnv* = object
    stage*: EnvStage
    level*: float32
    velocityGain*: float32

proc initAdsrParams*(sampleRate: float32, attackSec, decaySec, sustainLvl, releaseSec: float32): AdsrParams =
  let aSamples = max(1.0'f32, attackSec * sampleRate)
  let dSamples = max(1.0'f32, decaySec * sampleRate)
  let rSamples = max(1.0'f32, releaseSec * sampleRate)
  result.attackStep = 1.0'f32 / aSamples
  # Exponential decay multiplier approximation (1 - k/N) for deterministic freestanding Wasm
  result.decayCoef = 1.0'f32 - (4.6'f32 / dSamples)
  if result.decayCoef < 0.90'f32: result.decayCoef = 0.90'f32
  result.sustainLevel = sustainLvl
  result.releaseCoef = 1.0'f32 - (6.9'f32 / rSamples)
  if result.releaseCoef < 0.90'f32: result.releaseCoef = 0.90'f32

proc trigger*(env: var AdsrEnv, velocity: float32) {.inline.} =
  # Preserve current level on retrigger to prevent click discontinuities
  env.stage = esAttack
  env.velocityGain = velocity

proc release*(env: var AdsrEnv) {.inline.} =
  if env.stage != esIdle:
    env.stage = esRelease

proc reset*(env: var AdsrEnv) {.inline.} =
  env.stage = esIdle
  env.level = 0.0'f32
  env.velocityGain = 0.0'f32

proc step*(env: var AdsrEnv, p: AdsrParams): float32 {.inline.} =
  case env.stage
  of esIdle:
    env.level = 0.0'f32
  of esAttack:
    env.level += p.attackStep
    if env.level >= 1.0'f32:
      env.level = 1.0'f32
      env.stage = esDecay
  of esDecay:
    let delta = env.level - p.sustainLevel
    if delta <= 0.0005'f32:
      env.level = p.sustainLevel
      env.stage = esSustain
    else:
      env.level = p.sustainLevel + delta * p.decayCoef
  of esSustain:
    env.level = p.sustainLevel
  of esRelease:
    env.level *= p.releaseCoef
    if env.level <= 0.0002'f32:
      env.level = 0.0'f32
      env.stage = esIdle
  result = env.level * env.velocityGain

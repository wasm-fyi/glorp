const
  FrameW* = 256
  FrameH* = 256
  FramePixels* = FrameW * FrameH # 65536
  ChromaW* = 128
  ChromaH* = 128
  ChromaPixels* = ChromaW * ChromaH # 16384
  NumScales* = 5
  GaussRadius* = 5
  GaussTaps* = 11
  HistBins* = 32

  # Standard 8-bit SSIM stabilization constants (Wang et al. 2004):
  # C1 = (0.01 * 255)^2, C2 = (0.03 * 255)^2
  SsimC1* = 6.5025'f32
  SsimC2* = 58.5225'f32

  # Wang et al. (2003) 5-scale MS-SSIM empirical perceptual weights
  MsSsimBeta*: array[NumScales, float64] = [
    0.0448'f64,
    0.2856'f64,
    0.3001'f64,
    0.2363'f64,
    0.1333'f64
  ]
  MsSsimAlpha5* = 0.1333'f64

type
  DistortionKind* = enum
    dkIdentity = 0
    dkBlockyQuant = 1
    dkGaussianBlur = 2
    dkContrastDrift = 3
    dkAdditiveNoise = 4
    dkSevereArtifact = 5

  ScaleStats* = object
    meanL*: float64
    meanCS*: float64
    meanSsim*: float64
    minSsim*: float64
    worst5Pct*: float64
    hist*: array[HistBins, uint32]

  MsSsimReport* = object
    singleScaleSsim*: float64
    msSsimY*: float64
    ssimCb*: float64
    ssimCr*: float64
    compositeYuv*: float64
    worst5PctY*: float64
    scales*: array[NumScales, ScaleStats]

  YuvFrame* = object
    y*: array[FramePixels, float32]
    cb*: array[ChromaPixels, float32]
    cr*: array[ChromaPixels, float32]

  PyramidBuffers* = object
    # Scale 0: 256x256, 1: 128x128, 2: 64x64, 3: 32x32, 4: 16x16
    # Total pixels = 65536 + 16384 + 4096 + 1024 + 256 = 87296
    data*: array[87296, float32]
    offsets*: array[NumScales, int32]
    widths*: array[NumScales, int32]
    heights*: array[NumScales, int32]

proc initGauss11*(weights: var array[GaussTaps, float32]) =
  # Exact 11-tap Gaussian kernel for sigma = 1.5 (Wang et al. 2004)
  # Precomputed high-precision exp(-k^2 / 4.5) normalized to unit sum
  const raw: array[GaussTaps, float64] = [
    0.003865196215152010'f64,
    0.028565500501886875'f64,
    0.135335283236612702'f64,
    0.411112290507187451'f64,
    0.800737402916808146'f64,
    1.000000000000000000'f64,
    0.800737402916808146'f64,
    0.411112290507187451'f64,
    0.135335283236612702'f64,
    0.028565500501886875'f64,
    0.003865196215152010'f64
  ]
  var sum = 0.0'f64
  for i in 0 ..< GaussTaps:
    sum += raw[i]
  for i in 0 ..< GaussTaps:
    weights[i] = float32(raw[i] / sum)

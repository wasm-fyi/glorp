{.push checks: off.}

import unicode_words, knuth_plass

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc greedyLineCountAndDemerits(items: seq[KPItem], lineWidth: float64,
                                  flaggedDem: float64 = 3000.0,
                                  fitnessDem: float64 = 3000.0): tuple[lines: int, dem: float64] =
  var curW = 0.0
  var curY = 0.0
  var curZ = 0.0
  var lastBp = -1
  var lastW = 0.0
  var lastY = 0.0
  var lastZ = 0.0
  var lines = 0
  var dem = 0.0
  var startW = 0.0
  var startY = 0.0
  var startZ = 0.0
  var prevFlagged = false
  var prevFitness = 1

  for i in 0 ..< items.len:
    let it = items[i]
    let isBp = (it.kind == ikGlue and i > 0 and items[i - 1].kind == ikBox) or
               (it.kind == ikPenalty and it.penalty < InfinityPenalty)
    if isBp:
      let penW = if it.kind == ikPenalty: it.width else: 0.0
      if (curW - startW + penW) <= lineWidth + (curZ - startZ) or lastBp < 0:
        lastBp = i
        lastW = curW
        lastY = curY
        lastZ = curZ
      if (curW - startW + penW) > lineWidth + (curZ - startZ) or
         (it.kind == ikPenalty and it.penalty <= NegInfinityPenalty):
        let bp = lastBp
        let w = lastW - startW + (if items[bp].kind == ikPenalty: items[bp].width else: 0.0)
        let y = lastY - startY
        let z = lastZ - startZ
        let r =
          if w < lineWidth:
            if y > 1.0e-9: (lineWidth - w) / y else: 100.0
          elif w > lineWidth:
            if z > 1.0e-9: (lineWidth - w) / z else: -100.0
          else:
            0.0
        let absR = if r < 0.0: -r else: r
        let bad = 100.0 * absR * absR * absR
        let pen = if items[bp].kind == ikPenalty: items[bp].penalty else: 0.0
        var lineDem =
          if pen >= 0.0:
            let t = 1.0 + bad + pen
            t * t
          elif pen > NegInfinityPenalty:
            let t = 1.0 + bad
            t * t - pen * pen
          else:
            let t = 1.0 + bad
            t * t
        let curFlagged = items[bp].kind == ikPenalty and items[bp].flagged
        if curFlagged and prevFlagged:
          lineDem += flaggedDem
        let fit = if r < -0.5: 0 elif r <= 0.5: 1 elif r <= 1.0: 2 else: 3
        if abs(fit - prevFitness) > 1:
          lineDem += fitnessDem
        prevFlagged = curFlagged
        prevFitness = fit
        dem += lineDem
        inc lines
        # Advance past trailing glue
        var j = bp
        if items[j].kind == ikPenalty: inc j
        while j < items.len and items[j].kind == ikGlue:
          lastW += items[j].width
          lastY += items[j].stretch
          lastZ += items[j].shrink
          inc j
        startW = lastW
        startY = lastY
        startZ = lastZ
        lastBp = -1
    if it.kind == ikBox:
      curW += it.width
    elif it.kind == ikGlue:
      curW += it.width
      curY += it.stretch
      curZ += it.shrink
  (lines, dem)

proc verifyKATs(h: var uint64): bool =
  # 1. Classic paragraph where greedy first-fit creates an ugly loose line while Knuth-Plass balances
  let para1 = "In olden times when wishing still helped one, there lived a king whose daughters were all beautiful; " &
              "and the youngest was so beautiful that the sun itself, which has seen so much, was astonished whenever it shone in her face."
  let items1 = tokenizeParagraph(para1, 12.0, 18.0, 50.0, false)
  let kp1 = solveKnuthPlass(items1, @[260.0], 1.5)
  if kp1.positions.len < 4 or kp1.totalDemerits <= 0.0:
    return false
  let gr1 = greedyLineCountAndDemerits(items1, 260.0)
  # Knuth-Plass optimal demerits must not exceed greedy demerits
  if kp1.totalDemerits > gr1.dem + 1.0e-6:
    return false
  h = fnv64(h, uint64(kp1.positions.len))
  h = fnv64(h, uint64(int64(kp1.totalDemerits * 100.0)))

  # 2. Multi-byte UTF-8 Unicode paragraph (em-dash, accented Latin, soft hyphen, CJK)
  let para2 = "Typographie & Mise en page — L’équilibre des lignes dépend de la césure\u00ADsyllabique, " &
              "de l’élasticité des espaces, ainsi que du calcul dynamique (例: 漢字組み版と欧文混植の最適化) " &
              "pour éviter les rivières blanches dans les colonnes étroites."
  let items2 = tokenizeParagraph(para2, 11.0, 0.0, 45.0, false)
  let kp2 = solveKnuthPlass(items2, @[210.0, 210.0, 250.0], 1.2)
  if kp2.positions.len < 3:
    return false
  h = fnv64(h, uint64(kp2.positions.len))
  h = fnv64(h, uint64(int64(kp2.totalDemerits * 100.0)))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64
  if not verifyKATs(h):
    return 0xDEAD0001'u64

  const paragraphs = [
    "Computer typesetting requires breaking long paragraphs into lines of uniform visual density so that interword spaces neither stretch into distracting gaps nor compress into illegible collisions. By treating spaces as flexible glue with stretchability and shrinkability, dynamic programming finds the globally minimum-demerit sequence of breakpoints across an entire paragraph rather than making myopic line-by-line decisions.",
    "Über den Dächern der Altstadt — zwischen engen Gassen, historischen Buchdruckereien und modernen Ateliers — entstehen sorgfältig gesetzte Publikationen, deren Zeilenfall sowohl ästhetische Ausgewogenheit als auch technische Präzision widerspiegelt.",
    "La composición tipográfica óptima considera penalizaciones por partición de palabras con guión, penalizaciones adicionales por guiones consecutivos en líneas adyacentes, y penalizaciones de compatibilidad entre clases de ajuste muy apretadas y muy holgadas.",
    "In constrained multi-column layouts with floating sidebars or drop-caps, the available line width varies from line to line. Because the active breakpoint list indexes each candidate node by its line number, variable measure shapes such as L-shaped runarounds and circular insets are handled naturally inside the exact same O(n) average-time active-list recurrence."
  ]

  let widths = [230.0, 285.0, 340.0, 410.0]
  for pIdx in 0 ..< paragraphs.len:
    for wIdx in 0 ..< widths.len:
      let em = 10.5 + float64((pIdx + wIdx) and 3) * 0.75
      let ragged = ((pIdx + wIdx) and 1) == 1 and wIdx == 0
      let indent = if (pIdx and 1) == 0: em * 1.5 else: 0.0
      let items = tokenizeParagraph(paragraphs[pIdx], em, indent, 50.0, ragged)

      # Vary first-two-line widths for drop-cap / runaround simulation on paragraph 3
      var lw: seq[float64] = @[]
      if pIdx == 3:
        let baseW = widths[wIdx]
        lw = @[baseW * 0.72, baseW * 0.72, baseW * 0.86, baseW]
      else:
        lw = @[widths[wIdx]]

      let res = solveKnuthPlass(items, lw, 1.2, 3000.0, 3000.0)
      if res.positions.len == 0:
        return 0xDEAD0002'u64

      h = fnv64(h, uint64(res.positions.len))
      h = fnv64(h, uint64(res.passesUsed))
      h = fnv64(h, uint64(int64(res.totalDemerits * 100.0)))
      for k in 0 ..< res.positions.len:
        h = fnv64(h, uint64(res.positions[k]))
        h = fnv64(h, uint64(res.fitnesses[k]))
        h = fnv64(h, uint64(int64(res.ratios[k] * 1024.0)))
  h

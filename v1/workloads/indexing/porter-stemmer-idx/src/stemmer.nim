{.push checks: off.}

const
  MAX_WORD_LEN* = 64

type
  StemWord* = object
    chars*: array[MAX_WORD_LEN, char]
    len*: int

proc setWord*(w: var StemWord, s: string) =
  let n = if s.len > MAX_WORD_LEN: MAX_WORD_LEN else: s.len
  w.len = n
  for i in 0 ..< n:
    let ch = s[i]
    if ch >= 'A' and ch <= 'Z':
      w.chars[i] = char(ord(ch) + 32)
    else:
      w.chars[i] = ch

proc eqStr*(w: StemWord, s: string): bool =
  if w.len != s.len:
    return false
  for i in 0 ..< w.len:
    if w.chars[i] != s[i]:
      return false
  true

proc isConsonant(w: StemWord, i: int): bool =
  let ch = w.chars[i]
  case ch
  of 'a', 'e', 'i', 'o', 'u':
    false
  of 'y':
    if i == 0: true
    else: not isConsonant(w, i - 1)
  else:
    true

proc measure(w: StemWord, endLen: int): int =
  var n = 0
  var i = 0
  while true:
    if i >= endLen: return n
    if not isConsonant(w, i): break
    inc i
  inc i
  while true:
    while true:
      if i >= endLen: return n
      if isConsonant(w, i): break
      inc i
    inc i
    inc n
    while true:
      if i >= endLen: return n
      if not isConsonant(w, i): break
      inc i
    inc i

proc containsVowel(w: StemWord, endLen: int): bool =
  for i in 0 ..< endLen:
    if not isConsonant(w, i):
      return true
  false

proc endsDoubleConsonant(w: StemWord, endLen: int): bool =
  if endLen < 2:
    return false
  if w.chars[endLen - 1] != w.chars[endLen - 2]:
    return false
  isConsonant(w, endLen - 1)

proc endsCvc(w: StemWord, endLen: int): bool =
  if endLen < 3:
    return false
  if not isConsonant(w, endLen - 1) or isConsonant(w, endLen - 2) or not isConsonant(w, endLen - 3):
    return false
  let ch = w.chars[endLen - 1]
  ch != 'w' and ch != 'x' and ch != 'y'

proc endsWith(w: StemWord, suffix: string): bool =
  let sl = suffix.len
  if w.len < sl:
    return false
  let off = w.len - sl
  for i in 0 ..< sl:
    if w.chars[off + i] != suffix[i]:
      return false
  true

proc replaceSuffix(w: var StemWord, stemLen: int, rep: string) =
  var idx = stemLen
  for i in 0 ..< rep.len:
    if idx < MAX_WORD_LEN:
      w.chars[idx] = rep[i]
      inc idx
  w.len = idx

proc applyRuleList(w: var StemWord, rules: openArray[(string, string)], minMeasure: int): bool =
  for i in 0 ..< rules.len:
    let pat = rules[i][0]
    let rep = rules[i][1]
    if endsWith(w, pat):
      let stemLen = w.len - pat.len
      if measure(w, stemLen) > minMeasure:
        replaceSuffix(w, stemLen, rep)
      return true
  false

proc porterStem*(w: var StemWord) =
  if w.len <= 2:
    return

  # Step 1a
  if endsWith(w, "sses"):
    w.len -= 2
  elif endsWith(w, "ies"):
    w.len -= 2
  elif endsWith(w, "ss"):
    discard
  elif w.chars[w.len - 1] == 's':
    dec w.len

  # Step 1b
  var step1bExtra = false
  if endsWith(w, "eed"):
    let stemLen = w.len - 3
    if measure(w, stemLen) > 0:
      dec w.len
  elif endsWith(w, "ed"):
    let stemLen = w.len - 2
    if containsVowel(w, stemLen):
      w.len = stemLen
      step1bExtra = true
  elif endsWith(w, "ing"):
    let stemLen = w.len - 3
    if containsVowel(w, stemLen):
      w.len = stemLen
      step1bExtra = true

  if step1bExtra:
    if endsWith(w, "at") or endsWith(w, "bl") or endsWith(w, "iz"):
      if w.len < MAX_WORD_LEN:
        w.chars[w.len] = 'e'
        inc w.len
    elif endsDoubleConsonant(w, w.len):
      let last = w.chars[w.len - 1]
      if last != 'l' and last != 's' and last != 'z':
        dec w.len
    elif measure(w, w.len) == 1 and endsCvc(w, w.len):
      if w.len < MAX_WORD_LEN:
        w.chars[w.len] = 'e'
        inc w.len

  # Step 1c
  if w.len > 1 and w.chars[w.len - 1] == 'y':
    if containsVowel(w, w.len - 1):
      w.chars[w.len - 1] = 'i'

  # Step 2
  const STEP2_RULES = [
    ("ational", "ate"), ("tional", "tion"), ("enci", "ence"), ("anci", "ance"),
    ("izer", "ize"), ("bli", "ble"), ("alli", "al"), ("entli", "ent"),
    ("eli", "e"), ("ousli", "ous"), ("ization", "ize"), ("ation", "ate"),
    ("ator", "ate"), ("alism", "al"), ("iveness", "ive"), ("fulness", "ful"),
    ("ousness", "ous"), ("aliti", "al"), ("iviti", "ive"), ("biliti", "ble"),
    ("logi", "log")
  ]
  if w.len >= 3:
    discard applyRuleList(w, STEP2_RULES, 0)

  # Step 3
  const STEP3_RULES = [
    ("icate", "ic"), ("ative", ""), ("alize", "al"), ("iciti", "ic"),
    ("ical", "ic"), ("ful", ""), ("ness", "")
  ]
  if w.len >= 3:
    discard applyRuleList(w, STEP3_RULES, 0)

  # Step 4
  const STEP4_RULES = [
    ("al", ""), ("ance", ""), ("ence", ""), ("er", ""), ("ic", ""),
    ("able", ""), ("ible", ""), ("ant", ""), ("ement", ""), ("ment", ""),
    ("ent", ""), ("ou", ""), ("ism", ""), ("ate", ""), ("iti", ""),
    ("ous", ""), ("ive", ""), ("ize", "")
  ]
  var handled4 = false
  if endsWith(w, "ion"):
    let stemLen = w.len - 3
    if stemLen > 0 and (w.chars[stemLen - 1] == 's' or w.chars[stemLen - 1] == 't'):
      if measure(w, stemLen) > 1:
        w.len = stemLen
    handled4 = true
  if not handled4:
    for i in 0 ..< STEP4_RULES.len:
      let pat = STEP4_RULES[i][0]
      if endsWith(w, pat):
        let stemLen = w.len - pat.len
        if measure(w, stemLen) > 1:
          w.len = stemLen
        break

  # Step 5a
  if w.len > 1 and w.chars[w.len - 1] == 'e':
    let m = measure(w, w.len - 1)
    if m > 1 or (m == 1 and not endsCvc(w, w.len - 1)):
      dec w.len

  # Step 5b
  if w.len > 2 and endsDoubleConsonant(w, w.len) and w.chars[w.len - 1] == 'l':
    if measure(w, w.len) > 1:
      dec w.len

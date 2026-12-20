{.push checks: off.}

import stemmer

const
  LEX_CAP* = 1024 # power of two

type
  LexiconEntry* = object
    occupied*: bool
    hash*: uint64
    stemLen*: uint8
    stem*: array[32, char]
    totalFreq*: uint32
    docFreq*: uint32
    lastDocId*: int32

  Lexicon* = object
    entries*: array[LEX_CAP, LexiconEntry]
    uniqueStems*: int
    totalTokens*: int

proc hashWord*(w: StemWord): uint64 {.inline.} =
  var h = 14695981039346656037'u64
  for i in 0 ..< w.len:
    h = (h xor uint64(ord(w.chars[i]))) * 1099511628211'u64
  if h == 0'u64: 1'u64 else: h

proc initLexicon*(lex: var Lexicon) =
  lex.uniqueStems = 0
  lex.totalTokens = 0
  for i in 0 ..< LEX_CAP:
    lex.entries[i].occupied = false
    lex.entries[i].hash = 0'u64
    lex.entries[i].stemLen = 0'u8
    lex.entries[i].totalFreq = 0'u32
    lex.entries[i].docFreq = 0'u32
    lex.entries[i].lastDocId = -1'i32

proc sameStem(e: LexiconEntry, w: StemWord): bool {.inline.} =
  let n = if w.len > 32: 32 else: w.len
  if int(e.stemLen) != n:
    return false
  for i in 0 ..< n:
    if e.stem[i] != w.chars[i]:
      return false
  true

proc insertToken*(lex: var Lexicon, w: StemWord, docId: int32) =
  if w.len == 0:
    return
  inc lex.totalTokens
  let h = hashWord(w)
  let mask = LEX_CAP - 1
  var idx = int(h and uint64(mask))
  for step in 0 ..< LEX_CAP:
    if not lex.entries[idx].occupied:
      let n = if w.len > 32: 32 else: w.len
      lex.entries[idx].occupied = true
      lex.entries[idx].hash = h
      lex.entries[idx].stemLen = uint8(n)
      for i in 0 ..< n:
        lex.entries[idx].stem[i] = w.chars[i]
      lex.entries[idx].totalFreq = 1'u32
      lex.entries[idx].docFreq = 1'u32
      lex.entries[idx].lastDocId = docId
      inc lex.uniqueStems
      return
    elif lex.entries[idx].hash == h and sameStem(lex.entries[idx], w):
      inc lex.entries[idx].totalFreq
      if lex.entries[idx].lastDocId != docId:
        inc lex.entries[idx].docFreq
        lex.entries[idx].lastDocId = docId
      return
    idx = (idx + 1) and mask

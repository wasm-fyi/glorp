## Deterministic ISO 20022 camt.054.001.08 Notification Stream Generator

import iban

const
  Currencies: array[4, string] = ["EUR", "USD", "GBP", "CHF"]
  Countries: array[6, string]  = ["DE", "FR", "GB", "NL", "CH", "ES"]
  BbanLens: array[6, int]      = [18, 23, 18, 14, 17, 20]
  SubFmlys: array[4, string]   = ["ESCT", "RCDT", "DMCT", "STDO"]

proc splitmix64(s: var uint64): uint64 =
  s += 0x9e3779b97f4a7c15'u64
  var z = s
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc appendDigits(dst: var string; rng: var uint64; count: int; alphaPrefix: int = 0) =
  for i in 0 ..< count:
    if i < alphaPrefix:
      let ch = char(int('A') + int(splitmix64(rng) mod 26'u64))
      dst.add(ch)
    else:
      let d = char(int('0') + int(splitmix64(rng) mod 10'u64))
      dst.add(d)

proc appendAmountStr(dst: var string; cents: int64) =
  let whole = cents div 100
  let frac = cents mod 100
  dst.add($whole)
  dst.add('.')
  dst.add(char(int('0') + int(frac div 10)))
  dst.add(char(int('0') + int(frac mod 10)))

proc buildCamt054Corpus*(numEntries: int): string =
  var rng = 0x43414d54_30353408'u64
  result = newStringOfCap(numEntries * 360 + 512)
  result.add("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
  result.add("<Document><BkToCstmrDbtCdtNtfctn>")
  result.add("<GrpHdr><MsgId>CAMT054-20261218-BATCH01</MsgId><CreDtTm>2026-12-18T14:30:00Z</CreDtTm></GrpHdr>")
  result.add("<Ntfctn><Id>NTF-MAIN-001</Id><Acct><Id><IBAN>")
  result.add(makeValidIban("DE", "370400440532013000"))
  result.add("</IBAN></Id><Ccy>EUR</Ccy></Acct>")

  for i in 0 ..< numEntries:
    let cIdx = int(splitmix64(rng) mod 6'u64)
    let ccyIdx = int(splitmix64(rng) mod 4'u64)
    let isCrdt = (splitmix64(rng) and 1'u64) == 0'u64
    let cents = int64(250 + (splitmix64(rng) mod 2_500_000'u64))

    var bban = newStringOfCap(BbanLens[cIdx])
    let alphaPfx = if cIdx == 2 or cIdx == 3: 4 else: 0
    appendDigits(bban, rng, BbanLens[cIdx], alphaPfx)
    var partyIban = makeValidIban(Countries[cIdx], bban)

    # Inject ~5% corrupt IBAN check digits for validator verification
    if (i mod 23) == 11:
      let flipped = if partyIban[2] == '9': '0' else: char(int(partyIban[2]) + 1)
      partyIban[2] = flipped

    let anomaly = i mod 37
    result.add("<Ntry>")
    result.add("<NtryRef>REF")
    result.add($i)
    result.add("</NtryRef>")

    if anomaly == 13:
      # Malformed closing tag triggering Wasm 3.0 exception recovery
      result.add("<Amt Ccy=\"")
      result.add(Currencies[ccyIdx])
      result.add("\">")
      appendAmountStr(result, cents)
      result.add("</AmtBad>")
    elif anomaly == 29:
      # Invalid non-numeric amount triggering Wasm 3.0 exception recovery
      result.add("<Amt Ccy=\"")
      result.add(Currencies[ccyIdx])
      result.add("\">12X.45</Amt>")
    else:
      result.add("<Amt Ccy=\"")
      result.add(Currencies[ccyIdx])
      result.add("\">")
      appendAmountStr(result, cents)
      result.add("</Amt>")

    result.add("<CdtDbtInd>")
    result.add(if isCrdt: "CRDT" else: "DBIT")
    result.add("</CdtDbtInd>")
    result.add("<BkTxCd><Domn><Cd>PMNT</Cd><Fmly><Cd>RCDT</Cd><SubFmlyCd>")
    result.add(SubFmlys[i mod 4])
    result.add("</SubFmlyCd></Fmly></Domn></BkTxCd>")
    result.add("<NtryDtls><TxDtls><RltdPties>")
    if isCrdt:
      result.add("<DbtrAcct><Id><IBAN>")
      result.add(partyIban)
      result.add("</IBAN></Id></DbtrAcct>")
    else:
      result.add("<CdtrAcct><Id><IBAN>")
      result.add(partyIban)
      result.add("</IBAN></Id></CdtrAcct>")
    result.add("</RltdPties><RmtInf><Ustrd>INV-")
    result.add($(10000 + i))
    result.add("</Ustrd></RmtInf></TxDtls></NtryDtls>")

    if anomaly == 7:
      # Missing </Ntry> closing tag before next <Ntry> -> triggers mismatched-tag exception
      discard
    else:
      result.add("</Ntry>")

  result.add("</Ntfctn></BkToCstmrDbtCdtNtfctn></Document>")

fn is_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'9'
}

fn is_alpha(b : Byte) -> Bool {
  (b >= b'A' && b <= b'Z') || (b >= b'a' && b <= b'z')
}

fn slice_bytes_ascii(src : Bytes, start : Int, end : Int) -> String {
  let sb = StringBuilder::new()
  let mut i = start
  while i < end {
    sb.write_char(src[i].to_int().unsafe_to_char())
    i = i + 1
  }
  sb.to_string()
}

fn str_slice_ascii(s : String, start : Int, end : Int) -> String {
  let sb = StringBuilder::new()
  let len = s.length()
  let hi = if end < len { end } else { len }
  let mut i = if start < 0 { 0 } else { start }
  while i < hi {
    sb.write_char(s[i].to_int().unsafe_to_char())
    i = i + 1
  }
  sb.to_string()
}

fn parse_int_slice(s : String, start : Int, len : Int) -> Int {
  let mut acc = 0
  let end = start + len
  let hi = if end <= s.length() { end } else { s.length() }
  let mut i = start
  while i < hi {
    let ch = s[i].to_int()
    if ch >= 48 && ch <= 57 {
      acc = acc * 10 + (ch - 48)
    }
    i = i + 1
  }
  acc
}

/// Parses SWIFT decimal amounts like "125000,50" or "125000," into minor units (cents).
pub fn parse_swift_amount_cents(s : String, start : Int) -> (Int64, Int) {
  let len = s.length()
  let mut i = start
  let mut whole : Int64 = 0L
  let mut frac : Int64 = 0L
  let mut frac_digits = 0
  let mut seen_comma = false
  while i < len {
    let ch = s[i].to_int()
    if ch >= 48 && ch <= 57 {
      let d = (ch - 48).to_int64()
      if !seen_comma {
        whole = whole * 10L + d
      } else if frac_digits < 2 {
        frac = frac * 10L + d
        frac_digits = frac_digits + 1
      }
      i = i + 1
    } else if ch == 44 && !seen_comma { // ','
      seen_comma = true
      i = i + 1
    } else {
      break
    }
  }
  while frac_digits < 2 {
    frac = frac * 10L
    frac_digits = frac_digits + 1
  }
  (whole * 100L + frac, i)
}

pub fn compute_swift_chk(block4_body : Bytes, start : Int, end : Int) -> String {
  let mut h : UInt = 0x9E3779B9U
  let mut i = start
  while i < end {
    let b = block4_body[i].to_uint()
    h = (h ^ b) * 0x85EBCA6BU
    h = h ^ (h >> 13)
    i = i + 1
  }
  let hex = "0123456789ABCDEF"
  let sb = StringBuilder::new()
  let mut shift = 28
  while shift >= 0 {
    let nibble = ((h >> shift) & 0xFU).reinterpret_as_int()
    sb.write_char(hex[nibble].to_int().unsafe_to_char())
    shift = shift - 4
  }
  sb.to_string()
}

fn find_byte(src : Bytes, start : Int, end : Int, target : Byte) -> Int {
  let mut i = start
  while i < end {
    if src[i] == target {
      return i
    }
    i = i + 1
  }
  -1
}

fn find_block_close(src : Bytes, start : Int, limit : Int) -> Int {
  let mut depth = 0
  let mut i = start
  while i < limit {
    let b = src[i]
    if b == b'{' {
      depth = depth + 1
    } else if b == b'}' {
      depth = depth - 1
      if depth == 0 {
        return i
      }
    }
    i = i + 1
  }
  -1
}

fn is_tag_header_at(src : Bytes, pos : Int, limit : Int) -> Int {
  // Matches :NN: or :NNA:
  if pos + 4 > limit || src[pos] != b':' {
    return -1
  }
  if !is_digit(src[pos + 1]) || !is_digit(src[pos + 2]) {
    return -1
  }
  if src[pos + 3] == b':' {
    return pos + 4
  }
  if pos + 5 <= limit && is_alpha(src[pos + 3]) && src[pos + 4] == b':' {
    return pos + 5
  }
  -1
}

fn parse_block4_tags(src : Bytes, b4_start : Int, b4_end : Int) -> Array[SwiftTag] {
  let tags : Array[SwiftTag] = []
  let mut pos = b4_start
  // Skip leading \r\n after "{4:"
  while pos < b4_end && (src[pos] == b'\r' || src[pos] == b'\n') {
    pos = pos + 1
  }
  while pos < b4_end {
    if src[pos] == b'-' {
      break
    }
    let val_start = is_tag_header_at(src, pos, b4_end)
    if val_start < 0 {
      pos = pos + 1
      continue
    }
    let tag_name = slice_bytes_ascii(src, pos + 1, val_start - 1)
    // Scan forward until "\n:" or "\n-" or end
    let mut scan = val_start
    let mut val_end = b4_end
    while scan < b4_end {
      if src[scan] == b'\n' {
        let next = scan + 1
        if next < b4_end && (src[next] == b'-' || is_tag_header_at(src, next, b4_end) >= 0) {
          val_end = if scan > val_start && src[scan - 1] == b'\r' { scan - 1 } else { scan }
          pos = next
          break
        }
      }
      scan = scan + 1
    }
    if scan >= b4_end {
      val_end = b4_end
      pos = b4_end
    }
    let value = slice_bytes_ascii(src, val_start, val_end)
    tags.push({ tag: tag_name, value })
  }
  tags
}

/// Scans a single SWIFT FIN message `{1:...}{2:...}{3:...}{4:...}{5:...}` starting at `offset`.
pub fn parse_swift_envelope(src : Bytes, offset : Int, limit : Int) -> (SwiftEnvelope, Int) {
  let mut pos = offset
  let mut block1 = ""
  let mut msg_type = 0
  let mut direction = b'I'
  let mut bic = ""
  let mut uetr = ""
  let mut tags : Array[SwiftTag] = []
  let mut trailer_chk = ""
  let mut computed_chk = ""

  while pos < limit && src[pos] != b'{' {
    pos = pos + 1
  }
  while pos < limit && src[pos] == b'{' {
    let close = find_block_close(src, pos, limit)
    if close < 0 {
      break
    }
    if pos + 2 < close && src[pos + 2] == b':' {
      let block_id = src[pos + 1]
      if block_id == b'1' {
        block1 = slice_bytes_ascii(src, pos + 3, close)
        if close - (pos + 3) >= 15 {
          bic = slice_bytes_ascii(src, pos + 6, pos + 14)
        }
      } else if block_id == b'2' {
        if pos + 7 <= close {
          direction = src[pos + 3]
          let mt_str = slice_bytes_ascii(src, pos + 4, pos + 7)
          msg_type = parse_int_slice(mt_str, 0, 3)
        }
      } else if block_id == b'3' {
        // Extract {121:UETR} or {108:MUR}
        let body = slice_bytes_ascii(src, pos + 3, close)
        let mut k = 0
        while k + 5 < body.length() {
          if body[k] == '{' && body[k + 1] == '1' && body[k + 2] == '2' && body[k + 3] == '1' && body[k + 4] == ':' {
            let mut e = k + 5
            while e < body.length() && body[e] != '}' {
              e = e + 1
            }
            uetr = str_slice_ascii(body, k + 5, e)
            break
          }
          k = k + 1
        }
      } else if block_id == b'4' {
        // Block 4 ends with "\r\n-}" or "-}"
        let mut b4_end = close
        if b4_end > pos + 3 && src[b4_end - 1] == b'-' {
          b4_end = b4_end - 1
        }
        computed_chk = compute_swift_chk(src, pos + 3, b4_end)
        tags = parse_block4_tags(src, pos + 3, b4_end)
      } else if block_id == b'5' {
        let body = slice_bytes_ascii(src, pos + 3, close)
        let mut k = 0
        while k + 5 < body.length() {
          if body[k] == '{' && body[k + 1] == 'C' && body[k + 2] == 'H' && body[k + 3] == 'K' && body[k + 4] == ':' {
            let mut e = k + 5
            while e < body.length() && body[e] != '}' {
              e = e + 1
            }
            trailer_chk = str_slice_ascii(body, k + 5, e)
            break
          }
          k = k + 1
        }
      }
    }
    pos = close + 1
    // Peek if next char starts another block of same message or whitespace before next msg
    if pos < limit && (src[pos] == b'\r' || src[pos] == b'\n') {
      break
    }
  }
  while pos < limit && (src[pos] == b'\r' || src[pos] == b'\n' || src[pos] == b' ') {
    pos = pos + 1
  }
  let valid_checksum = trailer_chk.length() > 0 && trailer_chk == computed_chk
  ({ block1, msg_type, direction, bic, uetr, tags, trailer_chk, valid_checksum }, pos)
}

pub fn decode_mt103(env : SwiftEnvelope) -> Mt103Message {
  let mut tx_ref = ""
  let mut bank_op = ""
  let mut value_date = 0
  let mut currency = ""
  let mut amount_cents = 0L
  let mut ordering_cust = ""
  let mut ordering_inst = ""
  let mut account_with_inst = ""
  let mut beneficiary = ""
  let mut remittance_info = ""
  let mut charges_type = "SHA"
  let mut sender_charges_cents = 0L

  for tag in env.tags {
    if tag.tag == "20" {
      tx_ref = tag.value
    } else if tag.tag == "23B" {
      bank_op = tag.value
    } else if tag.tag == "32A" {
      if tag.value.length() >= 9 {
        value_date = parse_int_slice(tag.value, 0, 6)
        currency = str_slice_ascii(tag.value, 6, 9)
        let (cents, _) = parse_swift_amount_cents(tag.value, 9)
        amount_cents = cents
      }
    } else if tag.tag == "50K" || tag.tag == "50A" {
      ordering_cust = tag.value
    } else if tag.tag == "52A" {
      ordering_inst = tag.value
    } else if tag.tag == "57A" {
      account_with_inst = tag.value
    } else if tag.tag == "59" || tag.tag == "59A" {
      beneficiary = tag.value
    } else if tag.tag == "70" {
      remittance_info = tag.value
    } else if tag.tag == "71A" {
      charges_type = tag.value
    } else if tag.tag == "71F" {
      if tag.value.length() > 3 {
        let (fc, _) = parse_swift_amount_cents(tag.value, 3)
        sender_charges_cents = sender_charges_cents + fc
      }
    }
  }
  {
    tx_ref,
    uetr: env.uetr,
    bank_op,
    value_date,
    currency,
    amount_cents,
    ordering_cust,
    ordering_inst,
    account_with_inst,
    beneficiary,
    remittance_info,
    charges_type,
    sender_charges_cents,
  }
}

fn parse_balance_tag(val : String) -> Mt940Balance {
  if val.length() < 10 {
    return { is_credit: true, date: 0, currency: "", amount_cents: 0L }
  }
  let is_credit = val[0] == 'C'
  let date = parse_int_slice(val, 1, 6)
  let currency = str_slice_ascii(val, 7, 10)
  let (amount_cents, _) = parse_swift_amount_cents(val, 10)
  { is_credit, date, currency, amount_cents }
}

fn parse_tag61(val : String) -> Mt940Entry {
  // Format: YYMMDD[MMDD](C|D|RC|RD)[funds_code]<amount>N<3-char-type><cust_ref>[//<bank_ref>][\r\nsupplementary]
  let len = val.length()
  let value_date = if len >= 6 { parse_int_slice(val, 0, 6) } else { 0 }
  let mut idx = 6
  let mut entry_month_day = 0
  if idx + 4 <= len && val[idx] >= '0' && val[idx] <= '9' {
    entry_month_day = parse_int_slice(val, idx, 4)
    idx = idx + 4
  }
  let mut dc_mark = "C"
  let mut is_credit = true
  let mut is_reversal = false
  if idx + 1 < len && val[idx] == 'R' {
    is_reversal = true
    if val[idx + 1] == 'D' {
      dc_mark = "RD"
      is_credit = false
    } else {
      dc_mark = "RC"
      is_credit = true
    }
    idx = idx + 2
  } else if idx < len {
    if val[idx] == 'D' {
      dc_mark = "D"
      is_credit = false
    }
    idx = idx + 1
  }
  let mut funds_code = b' '
  if idx < len && (val[idx] < '0' || val[idx] > '9') {
    funds_code = val[idx].to_int().to_byte()
    idx = idx + 1
  }
  let (amount_cents, after_amt) = parse_swift_amount_cents(val, idx)
  idx = after_amt
  let mut tx_type = ""
  if idx + 4 <= len {
    tx_type = str_slice_ascii(val, idx, idx + 4)
    idx = idx + 4
  }
  // Split first line vs supplementary line
  let mut nl = idx
  while nl < len && val[nl] != '\r' && val[nl] != '\n' {
    nl = nl + 1
  }
  let ref_line = str_slice_ascii(val, idx, nl)
  let mut slash_pos = -1
  let mut j = 0
  while j + 1 < ref_line.length() {
    if ref_line[j] == '/' && ref_line[j + 1] == '/' {
      slash_pos = j
      break
    }
    j = j + 1
  }
  let cust_ref = if slash_pos >= 0 { str_slice_ascii(ref_line, 0, slash_pos) } else { ref_line }
  let bank_ref = if slash_pos >= 0 { str_slice_ascii(ref_line, slash_pos + 2, ref_line.length()) } else { "" }
  let mut sup_start = nl
  while sup_start < len && (val[sup_start] == '\r' || val[sup_start] == '\n') {
    sup_start = sup_start + 1
  }
  let supplementary = if sup_start < len { str_slice_ascii(val, sup_start, len) } else { "" }
  {
    value_date,
    entry_month_day,
    dc_mark,
    is_credit,
    is_reversal,
    funds_code,
    amount_cents,
    tx_type,
    cust_ref,
    bank_ref,
    supplementary,
    info_86: "",
  }
}

pub fn decode_mt940(env : SwiftEnvelope) -> Mt940Statement {
  let mut tx_ref = ""
  let mut account_id = ""
  let mut stmt_seq = ""
  let mut opening_bal : Mt940Balance = { is_credit: true, date: 0, currency: "", amount_cents: 0L }
  let mut closing_bal : Mt940Balance = { is_credit: true, date: 0, currency: "", amount_cents: 0L }
  let mut avail_bal : Mt940Balance = { is_credit: true, date: 0, currency: "", amount_cents: 0L }
  let entries : Array[Mt940Entry] = []

  for tag in env.tags {
    if tag.tag == "20" {
      tx_ref = tag.value
    } else if tag.tag == "25" {
      account_id = tag.value
    } else if tag.tag == "28C" || tag.tag == "28" {
      stmt_seq = tag.value
    } else if tag.tag == "60F" || tag.tag == "60M" {
      opening_bal = parse_balance_tag(tag.value)
    } else if tag.tag == "61" {
      entries.push(parse_tag61(tag.value))
    } else if tag.tag == "86" {
      if entries.length() > 0 {
        let last_idx = entries.length() - 1
        let prev = entries[last_idx]
        entries[last_idx] = { ..prev, info_86: tag.value }
      }
    } else if tag.tag == "62F" || tag.tag == "62M" {
      closing_bal = parse_balance_tag(tag.value)
    } else if tag.tag == "64" {
      avail_bal = parse_balance_tag(tag.value)
    }
  }

  let mut running = if opening_bal.is_credit { opening_bal.amount_cents } else { -opening_bal.amount_cents }
  for e in entries {
    let signed_amt = if e.is_credit {
      if e.is_reversal { -e.amount_cents } else { e.amount_cents }
    } else {
      if e.is_reversal { e.amount_cents } else { -e.amount_cents }
    }
    running = running + signed_amt
  }
  let expected_close = if closing_bal.is_credit { closing_bal.amount_cents } else { -closing_bal.amount_cents }
  let balance_reconciled = running == expected_close

  {
    tx_ref,
    account_id,
    stmt_seq,
    opening_bal,
    closing_bal,
    avail_bal,
    entries,
    balance_reconciled,
  }
}

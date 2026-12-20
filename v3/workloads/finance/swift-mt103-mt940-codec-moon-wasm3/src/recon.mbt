fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn fnv1a_str(h_in : UInt64, s : String) -> UInt64 {
  let mut h = h_in
  let mut i = 0
  while i < s.length() {
    h = (h ^ s[i].to_int().to_uint64()) * 1099511628211UL
    i = i + 1
  }
  h
}

fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  let mut i = 0
  while i < 8 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
    i = i + 1
  }
  h
}

fn write_ascii(buf : @buffer.Buffer, s : String) -> Unit {
  let mut i = 0
  while i < s.length() {
    buf.write_byte(s[i].to_int().to_byte())
    i = i + 1
  }
}

fn fmt_2d(v : Int) -> String {
  let d1 = (v / 10) % 10
  let d0 = v % 10
  let sb = StringBuilder::new()
  sb.write_char((48 + d1).unsafe_to_char())
  sb.write_char((48 + d0).unsafe_to_char())
  sb.to_string()
}

fn fmt_swift_cents(cents_in : Int64) -> String {
  let cents = if cents_in < 0L { -cents_in } else { cents_in }
  let whole = cents / 100L
  let frac = (cents % 100L).to_int()
  let whole_str = whole.to_string()
  let sb = StringBuilder::new()
  sb.write_string(whole_str)
  sb.write_char(',')
  sb.write_char((48 + frac / 10).unsafe_to_char())
  sb.write_char((48 + frac % 10).unsafe_to_char())
  sb.to_string()
}

fn fmt_ref(prefix : String, idx : Int) -> String {
  let sb = StringBuilder::new()
  sb.write_string(prefix)
  sb.write_string(fmt_2d(idx / 100))
  sb.write_string(fmt_2d(idx % 100))
  sb.to_string()
}

fn fmt_uetr(seed : UInt64) -> String {
  let hex = "0123456789abcdef"
  let sb = StringBuilder::new()
  let mut s = seed
  let mut i = 0
  while i < 32 {
    if i == 8 || i == 12 || i == 16 || i == 20 {
      sb.write_char('-')
    }
    if i % 16 == 0 {
      s = splitmix64(s)
    }
    let nib = ((s >> ((i % 16) * 4)) & 0xFUL).to_int()
    sb.write_char(hex[nib].to_int().unsafe_to_char())
    i = i + 1
  }
  sb.to_string()
}

fn emit_block4_with_trailer(out : @buffer.Buffer, b4_body : Bytes) -> Unit {
  write_ascii(out, "{4:\r\n")
  out.write_bytes(b4_body)
  write_ascii(out, "-}")
  // Trailer checksum is computed over everything inside {4:...-} before '-'
  let full_b4 = @buffer.new()
  write_ascii(full_b4, "\r\n")
  full_b4.write_bytes(b4_body)
  let raw = full_b4.to_bytes()
  let chk = compute_swift_chk(raw, 0, raw.length())
  write_ascii(out, "{5:{CHK:")
  write_ascii(out, chk)
  write_ascii(out, "}}\r\n")
}

/// Synthesizes a realistic multi-currency SWIFT FIN batch of MT103 wire instructions
/// and corresponding MT940 Nostro end-of-day cash statements with exact matches,
/// SHA/BEN fee deductions, value-date shifts, reversals, and reconciliation breaks.
pub fn synthesize_swift_batch(num_wires : Int, seed_in : UInt64) -> Bytes {
  let out = @buffer.new()
  let ccys = ["USD", "EUR", "GBP", "CHF"]
  let bics = ["CHASUS33XXXX", "DEUTDEFFXXXX", "BARCGB22XXXX", "UBSWCHZHXXXX"]
  let acct_ids = ["CHASUS33/001948271", "DEUTDEFF/882019442", "BARCGB22/559012883", "UBSWCHZH/330198441"]
  let dates = [260414, 260415, 260416, 260417]
  let charges = ["OUR", "SHA", "BEN"]

  let mut rng = seed_in

  // Per-account MT940 line accumulators
  let acct_lines : Array[Array[String]] = [[], [], [], []]
  let acct_infos : Array[Array[String]] = [[], [], [], []]
  let acct_nets : Array[Int64] = [0L, 0L, 0L, 0L]

  let mut i = 0
  while i < num_wires {
    rng = splitmix64(rng)
    let acct_idx = (rng & 3UL).to_int()
    let ccy = ccys[acct_idx]
    let bic = bics[acct_idx]
    let dt_idx = ((rng >> 4) & 3UL).to_int()
    let vdate = dates[dt_idx]
    let chg_idx = ((rng >> 8) % 3UL).to_int()
    let chg = charges[chg_idx]
    let amt_cents = 150000L + ((rng >> 12) % 9850000UL).to_int64()
    let tx_ref = fmt_ref("WIRE26", i + 1)
    let uetr = fmt_uetr(rng ^ (i + 1).to_uint64())
    let is_credit = ((rng >> 2) & 1UL) == 1UL

    // Serialize MT103 wire
    write_ascii(out, "{1:F01CITIUS33AXXX0001000001}{2:I103")
    write_ascii(out, bic)
    write_ascii(out, "N}{3:{121:")
    write_ascii(out, uetr)
    write_ascii(out, "}}")

    let b4 = @buffer.new()
    write_ascii(b4, ":20:")
    write_ascii(b4, tx_ref)
    write_ascii(b4, "\r\n:23B:CRED\r\n:32A:")
    write_ascii(b4, vdate.to_string())
    write_ascii(b4, ccy)
    write_ascii(b4, fmt_swift_cents(amt_cents))
    write_ascii(b4, "\r\n:50K:/US90812345\r\nACME TREASURY CORP\r\nNEW YORK NY\r\n:52A:CITIUS33XXX\r\n:57A:")
    write_ascii(b4, bic)
    write_ascii(b4, "\r\n:59:/ACC")
    write_ascii(b4, fmt_2d(i % 99))
    write_ascii(b4, "\r\nGLOBAL COUNTERPARTY LTD\r\n:70:INV-")
    write_ascii(b4, tx_ref)
    write_ascii(b4, " NOSTRO FUNDING\r\n:71A:")
    write_ascii(b4, chg)
    write_ascii(b4, "\r\n")
    if chg == "BEN" {
      write_ascii(b4, ":71F:")
      write_ascii(b4, ccy)
      write_ascii(b4, "25,00\r\n")
    }
    emit_block4_with_trailer(out, b4.to_bytes())

    // Inject realistic reconciliation scenarios into MT940 statement
    let scenario = (i * 7 + (rng >> 30).to_int()) % 20
    if scenario == 19 {
      // Unmatched wire (in-transit / cut-off break), omit from MT940
      i = i + 1
      continue
    }

    let stmt_amt = if scenario == 15 || scenario == 16 {
      // Fee deducted at correspondent (SHA/BEN)
      let fee = if chg == "BEN" { 2500L } else { 1850L }
      if amt_cents > fee { amt_cents - fee } else { amt_cents }
    } else {
      amt_cents
    }

    let stmt_date = if scenario == 17 {
      // T+1 settlement date shift
      vdate + 1
    } else {
      vdate
    }

    let dc = if is_credit { "C" } else { "D" }
    let mmdd = fmt_2d((stmt_date / 100) % 100) + fmt_2d(stmt_date % 100)
    let bank_ref = fmt_ref("CORR", 5000 + i)
    let line61 = stmt_date.to_string() +
      mmdd +
      dc +
      "R" +
      fmt_swift_cents(stmt_amt) +
      "NTRF" +
      tx_ref +
      "//" +
      bank_ref +
      "\r\n/ORDP/ACME TREASURY"
    let info86 = "/EREF/" + tx_ref + "/UETR/" + str_slice_ascii(uetr, 0, 16) + "/CCY/" + ccy
    acct_lines[acct_idx].push(line61)
    acct_infos[acct_idx].push(info86)
    acct_nets[acct_idx] = acct_nets[acct_idx] + (if is_credit { stmt_amt } else { -stmt_amt })

    if scenario == 18 {
      // Duplicate reversal entry (RC/RD) + unmatched bank fee
      let rev_dc = if is_credit { "RC" } else { "RD" }
      let rev_line = stmt_date.to_string() +
        mmdd +
        rev_dc +
        "R" +
        fmt_swift_cents(stmt_amt) +
        "NTRF" +
        tx_ref +
        "//REV" +
        bank_ref
      acct_lines[acct_idx].push(rev_line)
      acct_infos[acct_idx].push("/REVERSAL/" + tx_ref)
      let rev_delta = if is_credit { -stmt_amt } else { stmt_amt }
      acct_nets[acct_idx] = acct_nets[acct_idx] + rev_delta

      let fee_line = stmt_date.to_string() + mmdd + "DR15,00NCHGNONREF//FEE" + fmt_ref("", i)
      acct_lines[acct_idx].push(fee_line)
      acct_infos[acct_idx].push("/CHARGES/CORRESPONDENT FEE")
      acct_nets[acct_idx] = acct_nets[acct_idx] - 1500L
    }

    i = i + 1
  }

  // Emit 4 MT940 end-of-day Nostro statements
  let mut a = 0
  while a < 4 {
    let open_cents = 500000000L + (a.to_int64() * 125000000L)
    let close_cents = open_cents + acct_nets[a]
    let close_mark = if close_cents >= 0L { "C" } else { "D" }
    write_ascii(out, "{1:F01CITIUS33AXXX000200000")
    write_ascii(out, a.to_string())
    write_ascii(out, "}{2:O9400800260417")
    write_ascii(out, bics[a])
    write_ascii(out, "00010000012604170800N}")

    let b4 = @buffer.new()
    write_ascii(b4, ":20:STMT2604170")
    write_ascii(b4, a.to_string())
    write_ascii(b4, "\r\n:25:")
    write_ascii(b4, acct_ids[a])
    write_ascii(b4, "\r\n:28C:00105/001\r\n:60F:C260414")
    write_ascii(b4, ccys[a])
    write_ascii(b4, fmt_swift_cents(open_cents))
    write_ascii(b4, "\r\n")

    let lines = acct_lines[a]
    let infos = acct_infos[a]
    let mut k = 0
    while k < lines.length() {
      write_ascii(b4, ":61:")
      write_ascii(b4, lines[k])
      write_ascii(b4, "\r\n:86:")
      write_ascii(b4, infos[k])
      write_ascii(b4, "\r\n")
      k = k + 1
    }

    write_ascii(b4, ":62F:")
    write_ascii(b4, close_mark)
    write_ascii(b4, "260417")
    write_ascii(b4, ccys[a])
    write_ascii(b4, fmt_swift_cents(close_cents))
    write_ascii(b4, "\r\n:64:")
    write_ascii(b4, close_mark)
    write_ascii(b4, "260417")
    write_ascii(b4, ccys[a])
    write_ascii(b4, fmt_swift_cents(close_cents))
    write_ascii(b4, "\r\n")
    emit_block4_with_trailer(out, b4.to_bytes())
    a = a + 1
  }

  out.to_bytes()
}

fn abs_int(x : Int) -> Int {
  if x < 0 { -x } else { x }
}

/// Parses the SWIFT FIN stream and performs Nostro reconciliation between MT103 wires and MT940 statements.
pub fn reconcile_swift_stream(stream : Bytes) -> ReconResult {
  let limit = stream.length()
  let wires : Array[Mt103Message] = []
  let stmts : Array[Mt940Statement] = []
  let mut digest : UInt64 = 14695981039346656037UL
  let mut invalid_chks = 0

  let mut pos = 0
  while pos < limit {
    let (env, next_pos) = parse_swift_envelope(stream, pos, limit)
    if next_pos <= pos {
      break
    }
    pos = next_pos
    if !env.valid_checksum {
      invalid_chks = invalid_chks + 1
    }
    digest = fnv1a_u64(digest, env.msg_type.to_uint64())
    digest = fnv1a_str(digest, env.trailer_chk)
    if env.msg_type == 103 {
      wires.push(decode_mt103(env))
    } else if env.msg_type == 940 {
      stmts.push(decode_mt940(env))
    }
  }

  // Index MT103 wires by tx_ref using core HashMap
  let wire_by_ref : @hashmap.HashMap[String, Int] = @hashmap.new()
  let wire_matched : FixedArray[Bool] = FixedArray::make(wires.length(), false)
  let mut wi = 0
  while wi < wires.length() {
    wire_by_ref.set(wires[wi].tx_ref, wi)
    digest = fnv1a_str(digest, wires[wi].tx_ref)
    digest = fnv1a_u64(digest, wires[wi].amount_cents.reinterpret_as_uint64())
    wi = wi + 1
  }

  let mut matched_exact = 0
  let mut matched_fee = 0
  let mut matched_date_tol = 0
  let mut reversals = 0
  let mut unmatched_lines = 0
  let mut total_matched_cents = 0L
  let mut total_fee_variance_cents = 0L
  let mut balance_breaks = invalid_chks

  for stmt in stmts {
    if !stmt.balance_reconciled {
      balance_breaks = balance_breaks + 1
    }
    digest = fnv1a_str(digest, stmt.account_id)
    digest = fnv1a_u64(digest, stmt.closing_bal.amount_cents.reinterpret_as_uint64())
    let stmt_ccy = stmt.closing_bal.currency

    for entry in stmt.entries {
      digest = fnv1a_str(digest, entry.cust_ref)
      digest = fnv1a_u64(digest, entry.amount_cents.reinterpret_as_uint64())
      if entry.is_reversal {
        reversals = reversals + 1
        continue
      }
      match wire_by_ref.get(entry.cust_ref) {
        Some(idx) => {
          let w = wires[idx]
          if w.currency != stmt_ccy {
            unmatched_lines = unmatched_lines + 1
            continue
          }
          let diff = w.amount_cents - entry.amount_cents
          let abs_diff = if diff < 0L { -diff } else { diff }
          let date_delta = abs_int(w.value_date - entry.value_date)
          if diff == 0L && date_delta == 0 {
            matched_exact = matched_exact + 1
            wire_matched[idx] = true
            total_matched_cents = total_matched_cents + entry.amount_cents
          } else if diff == 0L && date_delta <= 2 {
            matched_date_tol = matched_date_tol + 1
            wire_matched[idx] = true
            total_matched_cents = total_matched_cents + entry.amount_cents
          } else if diff > 0L && abs_diff <= 5000L && date_delta <= 2 {
            // Fee deduction by correspondent bank (up to 50.00 major units)
            matched_fee = matched_fee + 1
            wire_matched[idx] = true
            total_matched_cents = total_matched_cents + entry.amount_cents
            total_fee_variance_cents = total_fee_variance_cents + diff
          } else {
            unmatched_lines = unmatched_lines + 1
          }
        }
        None => {
          unmatched_lines = unmatched_lines + 1
        }
      }
    }
  }

  let mut unmatched_wires = 0
  let mut k = 0
  while k < wire_matched.length() {
    if !wire_matched[k] {
      unmatched_wires = unmatched_wires + 1
    }
    k = k + 1
  }

  digest = fnv1a_u64(digest, matched_exact.to_uint64())
  digest = fnv1a_u64(digest, matched_fee.to_uint64())
  digest = fnv1a_u64(digest, matched_date_tol.to_uint64())
  digest = fnv1a_u64(digest, reversals.to_uint64())
  digest = fnv1a_u64(digest, unmatched_wires.to_uint64())
  digest = fnv1a_u64(digest, unmatched_lines.to_uint64())
  digest = fnv1a_u64(digest, total_matched_cents.reinterpret_as_uint64())
  digest = fnv1a_u64(digest, total_fee_variance_cents.reinterpret_as_uint64())
  digest = fnv1a_u64(digest, balance_breaks.to_uint64())

  {
    matched_exact,
    matched_fee,
    matched_date_tol,
    reversals,
    unmatched_wires,
    unmatched_lines,
    total_matched_cents,
    total_fee_variance_cents,
    balance_breaks,
    digest,
  }
}

pub struct SwiftTag {
  tag : String
  value : String
}

pub struct SwiftEnvelope {
  block1 : String
  msg_type : Int
  direction : Byte
  bic : String
  uetr : String
  tags : Array[SwiftTag]
  trailer_chk : String
  valid_checksum : Bool
}

pub struct Mt103Message {
  tx_ref : String
  uetr : String
  bank_op : String
  value_date : Int // YYMMDD
  currency : String
  amount_cents : Int64
  ordering_cust : String
  ordering_inst : String
  account_with_inst : String
  beneficiary : String
  remittance_info : String
  charges_type : String // OUR, SHA, BEN
  sender_charges_cents : Int64
}

pub struct Mt940Balance {
  is_credit : Bool
  date : Int // YYMMDD
  currency : String
  amount_cents : Int64
}

pub struct Mt940Entry {
  value_date : Int // YYMMDD
  entry_month_day : Int // MMDD
  dc_mark : String // C, D, RC, RD
  is_credit : Bool
  is_reversal : Bool
  funds_code : Byte
  amount_cents : Int64
  tx_type : String // NTRF, NCHG, NFEX, NCHK
  cust_ref : String
  bank_ref : String
  supplementary : String
  info_86 : String
}

pub struct Mt940Statement {
  tx_ref : String
  account_id : String
  stmt_seq : String
  opening_bal : Mt940Balance
  closing_bal : Mt940Balance
  avail_bal : Mt940Balance
  entries : Array[Mt940Entry]
  balance_reconciled : Bool
}

pub enum MatchStatus {
  ExactMatch
  FeeAdjustedMatch
  DateToleranceMatch
  ReversalPair
  UnmatchedWire
  UnmatchedStatementLine
}

pub struct ReconResult {
  matched_exact : Int
  matched_fee : Int
  matched_date_tol : Int
  reversals : Int
  unmatched_wires : Int
  unmatched_lines : Int
  total_matched_cents : Int64
  total_fee_variance_cents : Int64
  balance_breaks : Int
  digest : UInt64
}

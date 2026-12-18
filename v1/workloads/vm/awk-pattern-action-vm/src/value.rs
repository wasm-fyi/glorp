use alloc::format;
use alloc::string::String;
use core::cmp::Ordering;

#[derive(Clone, Debug)]
pub enum AwkVal {
    Uninit,
    Num(f64),
    Str(String),
    /// Numeric string (e.g. field "$3" parsed from "200" or "12.5"):
    /// preserves exact string representation while supporting numeric comparison.
    StrNum(String, f64),
}

pub fn parse_awk_number(s: &str) -> (f64, bool) {
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() && (bytes[i] == b' ' || bytes[i] == b'\t') {
        i += 1;
    }
    if i >= bytes.len() {
        return (0.0, false);
    }
    let mut neg = false;
    if bytes[i] == b'-' {
        neg = true;
        i += 1;
    } else if bytes[i] == b'+' {
        i += 1;
    }
    let start = i;
    let mut int_part: f64 = 0.0;
    let mut saw_digit = false;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        saw_digit = true;
        int_part = int_part * 10.0 + ((bytes[i] - b'0') as f64);
        i += 1;
    }
    let mut frac_part: f64 = 0.0;
    let mut frac_div: f64 = 1.0;
    if i < bytes.len() && bytes[i] == b'.' {
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            saw_digit = true;
            frac_part = frac_part * 10.0 + ((bytes[i] - b'0') as f64);
            frac_div *= 10.0;
            i += 1;
        }
    }
    if !saw_digit || i == start {
        return (0.0, false);
    }
    let mut val = int_part + (frac_part / frac_div);
    if neg {
        val = -val;
    }
    // Check if remainder is only trailing whitespace -> qualifies as StrNum
    let mut j = i;
    while j < bytes.len() && (bytes[j] == b' ' || bytes[j] == b'\t') {
        j += 1;
    }
    (val, j == bytes.len())
}

pub fn make_field_val(s: String) -> AwkVal {
    let (num, full_numeric) = parse_awk_number(&s);
    if full_numeric {
        AwkVal::StrNum(s, num)
    } else {
        AwkVal::Str(s)
    }
}

pub fn format_awk_num(v: f64) -> String {
    if v == 0.0 {
        return String::from("0");
    }
    let rounded = (v as i64) as f64;
    if (v - rounded).abs() < 1e-9 && v.abs() < 1e15 {
        return format!("{}", v as i64);
    }
    let scaled = (v * 100.0 + if v >= 0.0 { 0.5 } else { -0.5 }) as i64;
    let abs_s = scaled.abs();
    let whole = abs_s / 100;
    let frac = abs_s % 100;
    if scaled < 0 {
        format!("-{}.{:02}", whole, frac)
    } else {
        format!("{}.{:02}", whole, frac)
    }
}

impl AwkVal {
    pub fn to_num(&self) -> f64 {
        match self {
            AwkVal::Uninit => 0.0,
            AwkVal::Num(n) => *n,
            AwkVal::StrNum(_, n) => *n,
            AwkVal::Str(s) => parse_awk_number(s).0,
        }
    }

    pub fn to_str(&self) -> String {
        match self {
            AwkVal::Uninit => String::new(),
            AwkVal::Num(n) => format_awk_num(*n),
            AwkVal::Str(s) => s.clone(),
            AwkVal::StrNum(s, _) => s.clone(),
        }
    }

    pub fn to_bool(&self) -> bool {
        match self {
            AwkVal::Uninit => false,
            AwkVal::Num(n) => *n != 0.0,
            AwkVal::Str(s) => !s.is_empty(),
            AwkVal::StrNum(s, n) => !s.is_empty() && *n != 0.0,
        }
    }

    #[inline]
    pub fn is_numeric_for_cmp(&self) -> bool {
        matches!(self, AwkVal::Num(_) | AwkVal::StrNum(_, _))
    }

    pub fn awk_cmp(&self, other: &Self) -> Ordering {
        if (self.is_numeric_for_cmp() && other.is_numeric_for_cmp())
            || (matches!(self, AwkVal::Num(_)) && matches!(other, AwkVal::Uninit))
            || (matches!(self, AwkVal::Uninit) && matches!(other, AwkVal::Num(_)))
        {
            let a = self.to_num();
            let b = other.to_num();
            a.partial_cmp(&b).unwrap_or(Ordering::Equal)
        } else {
            self.to_str().cmp(&other.to_str())
        }
    }
}

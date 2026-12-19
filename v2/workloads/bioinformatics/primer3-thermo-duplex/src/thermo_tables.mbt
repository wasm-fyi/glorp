/// Base codes: A=0, C=1, G=2, T=3 (Watson-Crick complement of b is 3 - b)
pub fn is_wc_pair(a : Int, b : Int) -> Bool {
  a + b == 3
}

/// SantaLucia (1998) unified nearest-neighbor dH (kcal/mol) for 5'-b1 b2-3' / 3'-c1 c2-5'
pub fn nn_dh(b1 : Int, b2 : Int) -> Double {
  let key = (b1 << 2) | b2
  match key {
    0 => -7.9   // AA / TT
    15 => -7.9  // TT / AA
    3 => -7.2   // AT / TA
    12 => -7.2  // TA / AT
    4 => -8.5   // CA / GT
    14 => -8.5  // TG / AC
    11 => -8.4  // GT / CA
    1 => -8.4   // AC / TG
    7 => -7.8   // CT / GA
    2 => -7.8   // AG / TC
    8 => -8.2   // GA / CT
    13 => -8.2  // TC / AG
    6 => -10.6  // CG / GC
    9 => -9.8   // GC / CG
    10 => -8.0  // GG / CC
    5 => -8.0   // CC / GG
    _ => 0.0
  }
}

/// SantaLucia (1998) unified nearest-neighbor dS (cal / (mol * K))
pub fn nn_ds(b1 : Int, b2 : Int) -> Double {
  let key = (b1 << 2) | b2
  match key {
    0 => -22.2  // AA / TT
    15 => -22.2 // TT / AA
    3 => -20.4  // AT / TA
    12 => -21.3 // TA / AT
    4 => -22.7  // CA / GT
    14 => -22.7 // TG / AC
    11 => -22.4 // GT / CA
    1 => -22.4  // AC / TG
    7 => -21.0  // CT / GA
    2 => -21.0  // AG / TC
    8 => -22.2  // GA / CT
    13 => -22.2 // TC / AG
    6 => -27.2  // CG / GC
    9 => -24.4  // GC / CG
    10 => -19.9 // GG / CC
    5 => -19.9  // CC / GG
    _ => 0.0
  }
}

/// Nearest-neighbor free energy dG (kcal/mol) at temperature `temp_k` (Kelvin)
pub fn nn_dg(b1 : Int, b2 : Int, temp_k : Double) -> Double {
  nn_dh(b1, b2) - temp_k * (nn_ds(b1, b2) / 1000.0)
}

/// SantaLucia / Mathews hairpin loop entropy destabilization dG_37 (kcal/mol)
pub fn hairpin_loop_dg(loop_len : Int, temp_k : Double) -> Double {
  let base_37 = match loop_len {
    3 => 5.4
    4 => 5.6
    5 => 5.7
    6 => 5.4
    7 => 6.0
    8 => 5.5
    9 => 6.4
    _ => {
      if loop_len < 3 {
        12.0
      } else {
        6.4 + 1.75 * 0.0019872 * 310.15 * @math.ln(loop_len.to_double() / 9.0)
      }
    }
  }
  base_37 * (temp_k / 310.15)
}

/// Internal single-mismatch penalty (kcal/mol)
pub fn mismatch_dg(a : Int, b : Int) -> Double {
  // G-T wobble is significantly more stable than A-C or purine-purine clashes
  if (a == 2 && b == 3) || (a == 3 && b == 2) {
    0.45
  } else if (a == 0 && b == 2) || (a == 2 && b == 0) {
    1.10
  } else {
    1.65
  }
}

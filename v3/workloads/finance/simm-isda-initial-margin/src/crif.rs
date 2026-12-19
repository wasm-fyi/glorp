//! CRIF (Common Risk Interchange Format) CSV Generator & Real `csv-core` Parser.
//!
//! Produces realistic multi-asset bilateral netting-set CRIF CSV payloads and parses
//! them through `csv_core::Reader` into strongly-typed sensitivity records.

use csv_core::{ReadFieldResult, Reader};
use smallvec::SmallVec;
use std::fmt::Write as _;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum ProductClass {
    RatesFX = 0,
    Credit = 1,
    Equity = 2,
    Commodity = 3,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
pub enum RiskType {
    IRCurve,
    Inflation,
    XCcyBasis,
    IRVol,
    InflationVol,
    CreditQ,
    CreditVol,
    BaseCorr,
    CreditNonQ,
    CreditVolNonQ,
    Equity,
    EquityVol,
    Commodity,
    CommodityVol,
    FX,
    FXVol,
    ParamMultiplier,
    ParamFixedAddOn,
}

#[derive(Clone, Debug)]
pub struct CrifRecord {
    pub product_class: ProductClass,
    pub risk_type: RiskType,
    pub qualifier_id: u16, // Compact hashed/indexed currency, issuer, equity, or pair ID
    pub bucket: u8,        // 1..17, 0 = Residual
    pub tenor_idx: u8,     // 0..11 for IR/Vol tenors
    pub sub_curve: u8,     // 0..5 (OIS, Libor1m, Libor3m, Libor6m, Libor12m, Prime)
    pub amount_usd: f64,
}

#[derive(Clone, Debug)]
pub struct NettingSetSpec {
    pub csa_id: u32,
    pub threshold_usd: f64,
    pub mta_usd: f64,
    pub rounding_usd: f64,
    pub stress_scale: f64,
    pub seed: u64,
    pub profile: u8, // 0=RatesFX, 1=Credit, 2=Equity, 3=Commodity, 4=MultiAsset, 5=EM
}

pub const NETTING_SETS: [NettingSetSpec; 6] = [
    NettingSetSpec {
        csa_id: 1001,
        threshold_usd: 50_000_000.0,
        mta_usd: 500_000.0,
        rounding_usd: 10_000.0,
        stress_scale: 1.0,
        seed: 0x51AA_0001_2026_0001,
        profile: 0,
    },
    NettingSetSpec {
        csa_id: 1002,
        threshold_usd: 25_000_000.0,
        mta_usd: 250_000.0,
        rounding_usd: 10_000.0,
        stress_scale: 1.0,
        seed: 0x51AA_0002_2026_0002,
        profile: 1,
    },
    NettingSetSpec {
        csa_id: 1003,
        threshold_usd: 30_000_000.0,
        mta_usd: 500_000.0,
        rounding_usd: 5_000.0,
        stress_scale: 1.0,
        seed: 0x51AA_0003_2026_0003,
        profile: 2,
    },
    NettingSetSpec {
        csa_id: 1004,
        threshold_usd: 15_000_000.0,
        mta_usd: 250_000.0,
        rounding_usd: 10_000.0,
        stress_scale: 1.0,
        seed: 0x51AA_0004_2026_0004,
        profile: 3,
    },
    NettingSetSpec {
        csa_id: 1005,
        threshold_usd: 50_000_000.0,
        mta_usd: 500_000.0,
        rounding_usd: 10_000.0,
        stress_scale: 1.15,
        seed: 0x51AA_0005_2026_0005,
        profile: 4,
    },
    NettingSetSpec {
        csa_id: 1006,
        threshold_usd: 10_000_000.0,
        mta_usd: 100_000.0,
        rounding_usd: 5_000.0,
        stress_scale: 1.25,
        seed: 0x51AA_0006_2026_0006,
        profile: 5,
    },
];

#[inline]
fn splitmix64(s: &mut u64) -> u64 {
    *s = s.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *s;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[inline]
fn rand_signed(s: &mut u64, scale: f64) -> f64 {
    let r = (splitmix64(s) >> 11) as f64 * (1.0 / ((1u64 << 53) as f64));
    (r * 2.0 - 1.0) * scale
}

const CURRENCIES: [&str; 10] = [
    "USD", "EUR", "GBP", "JPY", "CHF", "AUD", "CAD", "BRL", "MXN", "ZAR",
];
const SUBCURVES: [&str; 4] = ["OIS", "Libor3m", "Libor6m", "Libor1m"];
const TENORS: [&str; 12] = [
    "2w", "1m", "3m", "6m", "1y", "2y", "3y", "5y", "10y", "15y", "20y", "30y",
];
const CREDIT_TENORS: [&str; 5] = ["1y", "2y", "3y", "5y", "10y"];

/// Generate a realistic CRIF CSV text payload for one bilateral netting set.
pub fn generate_crif_csv(spec: &NettingSetSpec) -> String {
    let mut rng = spec.seed;
    let mut out = String::with_capacity(28_000);
    out.push_str("ProductClass,RiskType,Qualifier,Bucket,Label1,Label2,AmountUSD\n");

    let sc = spec.stress_scale;

    // 1. Interest Rate Curves, Inflation, XCcyBasis, IRVol across currencies
    let ccy_count = match spec.profile {
        0 | 4 => 8,
        5 => 10,
        _ => 4,
    };
    let ir_scale = match spec.profile {
        0 => 1_850_000.0 * sc,
        4 => 1_200_000.0 * sc,
        5 => 750_000.0 * sc,
        _ => 320_000.0 * sc,
    };
    for c_idx in 0..ccy_count {
        let ccy = CURRENCIES[c_idx];
        let num_sub = if c_idx < 3 { 3 } else { 2 };
        for s_idx in 0..num_sub {
            for (t_idx, tenor) in TENORS.iter().enumerate() {
                if (splitmix64(&mut rng) & 3) == 0 && t_idx > 1 {
                    continue;
                }
                let amt = rand_signed(&mut rng, ir_scale / (1.0 + 0.15 * t_idx as f64));
                let _ = writeln!(
                    out,
                    "RatesFX,Risk_IRCurve,{},,{},{},{:.2}",
                    ccy, tenor, SUBCURVES[s_idx], amt
                );
            }
        }
        // Inflation & Cross-Currency Basis
        if c_idx < 5 {
            let inf_amt = rand_signed(&mut rng, ir_scale * 0.35);
            let _ = writeln!(out, "RatesFX,Risk_Inflation,{},,,,{:.2}", ccy, inf_amt);
        }
        if c_idx > 0 {
            let xccy_amt = rand_signed(&mut rng, ir_scale * 0.28);
            let _ = writeln!(out, "RatesFX,Risk_XCcyBasis,{},,,,{:.2}", ccy, xccy_amt);
        }
        // Swaption IRVol sensitivities across key expiry tenors
        for &t_idx in &[3usize, 4, 5, 7, 8, 10] {
            let vega = rand_signed(&mut rng, ir_scale * 42.0);
            let _ = writeln!(
                out,
                "RatesFX,Risk_IRVol,{},,{},,{:.2}",
                ccy, TENORS[t_idx], vega
            );
        }
    }

    // 2. FX Delta & FX Vega sensitivities
    let fx_scale = match spec.profile {
        0 | 4 | 5 => 42_000_000.0 * sc,
        _ => 11_000_000.0 * sc,
    };
    for c_idx in 1..ccy_count {
        let ccy = CURRENCIES[c_idx];
        let amt = rand_signed(&mut rng, fx_scale);
        let _ = writeln!(out, "RatesFX,Risk_FX,{},,,,{:.2}", ccy, amt);
        for &t_idx in &[2usize, 3, 4, 5] {
            let vega = rand_signed(&mut rng, fx_scale * 0.35);
            let _ = writeln!(
                out,
                "RatesFX,Risk_FXVol,USD{},,{},,{:.2}",
                ccy, TENORS[t_idx], vega
            );
        }
    }

    // 3. Credit Qualifying, CreditVol, BaseCorr, and Credit Non-Qualifying
    let cr_scale = match spec.profile {
        1 => 95_000.0 * sc,
        4 => 58_000.0 * sc,
        5 => 70_000.0 * sc,
        _ => 18_000.0 * sc,
    };
    let num_issuers = if spec.profile == 1 || spec.profile == 4 { 26 } else { 12 };
    for iss in 0..num_issuers {
        let bucket = if iss == num_issuers - 1 { 0 } else { (iss % 12) + 1 };
        let b_str = if bucket == 0 {
            String::from("Residual")
        } else {
            format!("{}", bucket)
        };
        for &ct in &CREDIT_TENORS {
            if (splitmix64(&mut rng) & 1) == 0 {
                let amt = rand_signed(&mut rng, cr_scale);
                let _ = writeln!(
                    out,
                    "Credit,Risk_CreditQ,ISSUER{:02},{},{},,{:.2}",
                    iss, b_str, ct, amt
                );
            }
        }
        if iss % 4 == 0 {
            let vega = rand_signed(&mut rng, cr_scale * 18.0);
            let _ = writeln!(
                out,
                "Credit,Risk_CreditVol,ISSUER{:02},{},5y,,{:.2}",
                iss, b_str, vega
            );
        }
    }
    // Base Correlation (CDX / iTraxx tranches)
    for tr in 0..4 {
        let bc = rand_signed(&mut rng, cr_scale * 12.0);
        let _ = writeln!(
            out,
            "Credit,Risk_BaseCorr,CDX_IG_S41,,TR{},,{:.2}",
            tr, bc
        );
    }
    // Credit Non-Qualifying (RMBS/CMBS)
    for s_idx in 0..6 {
        let b = if s_idx == 5 { "Residual" } else if s_idx < 3 { "1" } else { "2" };
        let amt = rand_signed(&mut rng, cr_scale * 0.45);
        let _ = writeln!(
            out,
            "Credit,Risk_CreditNonQ,RMBS{:02},{},5y,,{:.2}",
            s_idx, b, amt
        );
        if s_idx < 2 {
            let vega = rand_signed(&mut rng, cr_scale * 6.0);
            let _ = writeln!(
                out,
                "Credit,Risk_CreditVolNonQ,RMBS{:02},{},5y,,{:.2}",
                s_idx, b, vega
            );
        }
    }

    // 4. Equity Delta & Equity Vega
    let eq_scale = match spec.profile {
        2 => 18_500_000.0 * sc,
        4 => 9_800_000.0 * sc,
        _ => 3_100_000.0 * sc,
    };
    let num_eq = if spec.profile == 2 || spec.profile == 4 { 30 } else { 14 };
    for eq in 0..num_eq {
        let bucket = if eq == num_eq - 1 { 0 } else { (eq % 12) + 1 };
        let b_str = if bucket == 0 {
            String::from("Residual")
        } else {
            format!("{}", bucket)
        };
        let amt = rand_signed(&mut rng, eq_scale);
        let _ = writeln!(out, "Equity,Risk_Equity,EQ{:03},{},,,{:.2}", eq, b_str, amt);
        if eq % 2 == 0 {
            let t = TENORS[3 + (eq % 5)];
            let vega = rand_signed(&mut rng, eq_scale * 0.48);
            let _ = writeln!(
                out,
                "Equity,Risk_EquityVol,EQ{:03},{},{},,{:.2}",
                eq, b_str, t, vega
            );
        }
    }

    // 5. Commodity Delta & Commodity Vega
    let cm_scale = match spec.profile {
        3 => 14_000_000.0 * sc,
        4 => 6_500_000.0 * sc,
        _ => 1_900_000.0 * sc,
    };
    let num_cm = if spec.profile == 3 || spec.profile == 4 { 24 } else { 10 };
    for cm in 0..num_cm {
        let bucket = (cm % 17) + 1;
        let amt = rand_signed(&mut rng, cm_scale);
        let _ = writeln!(
            out,
            "Commodity,Risk_Commodity,CM{:02},{},,,{:.2}",
            cm, bucket, amt
        );
        if cm % 2 == 0 {
            let t = TENORS[2 + (cm % 5)];
            let vega = rand_signed(&mut rng, cm_scale * 0.42);
            let _ = writeln!(
                out,
                "Commodity,Risk_CommodityVol,CM{:02},{},{},,{:.2}",
                cm, bucket, t, vega
            );
        }
    }

    // 6. Product Class Multipliers & Fixed Add-On
    let _ = writeln!(out, "RatesFX,Param_ProductClassMultiplier,RatesFX,,,,1.02");
    let _ = writeln!(out, "Credit,Param_ProductClassMultiplier,Credit,,,,1.04");
    let _ = writeln!(out, "RatesFX,Param_AddOnFixedAmount,CSA_{},,,,{:.2}", spec.csa_id, 450_000.0 * sc);

    out
}

fn parse_product_class(s: &[u8]) -> ProductClass {
    match s {
        b"RatesFX" => ProductClass::RatesFX,
        b"Credit" => ProductClass::Credit,
        b"Equity" => ProductClass::Equity,
        b"Commodity" => ProductClass::Commodity,
        _ => ProductClass::RatesFX,
    }
}

fn parse_risk_type(s: &[u8]) -> Option<RiskType> {
    match s {
        b"Risk_IRCurve" => Some(RiskType::IRCurve),
        b"Risk_Inflation" => Some(RiskType::Inflation),
        b"Risk_XCcyBasis" => Some(RiskType::XCcyBasis),
        b"Risk_IRVol" => Some(RiskType::IRVol),
        b"Risk_InflationVol" => Some(RiskType::InflationVol),
        b"Risk_CreditQ" => Some(RiskType::CreditQ),
        b"Risk_CreditVol" => Some(RiskType::CreditVol),
        b"Risk_BaseCorr" => Some(RiskType::BaseCorr),
        b"Risk_CreditNonQ" => Some(RiskType::CreditNonQ),
        b"Risk_CreditVolNonQ" => Some(RiskType::CreditVolNonQ),
        b"Risk_Equity" => Some(RiskType::Equity),
        b"Risk_EquityVol" => Some(RiskType::EquityVol),
        b"Risk_Commodity" => Some(RiskType::Commodity),
        b"Risk_CommodityVol" => Some(RiskType::CommodityVol),
        b"Risk_FX" => Some(RiskType::FX),
        b"Risk_FXVol" => Some(RiskType::FXVol),
        b"Param_ProductClassMultiplier" => Some(RiskType::ParamMultiplier),
        b"Param_AddOnFixedAmount" => Some(RiskType::ParamFixedAddOn),
        _ => None,
    }
}

fn parse_tenor(s: &[u8]) -> u8 {
    match s {
        b"2w" => 0,
        b"1m" => 1,
        b"3m" => 2,
        b"6m" => 3,
        b"1y" => 4,
        b"2y" => 5,
        b"3y" => 6,
        b"5y" => 7,
        b"10y" => 8,
        b"15y" => 9,
        b"20y" => 10,
        b"30y" => 11,
        _ => 7,
    }
}

fn parse_subcurve(s: &[u8]) -> u8 {
    match s {
        b"OIS" => 0,
        b"Libor1m" => 1,
        b"Libor3m" => 2,
        b"Libor6m" => 3,
        b"Libor12m" => 4,
        b"Prime" => 5,
        _ => 0,
    }
}

fn parse_bucket(s: &[u8]) -> u8 {
    if s.is_empty() || s == b"Residual" {
        return 0;
    }
    let mut v = 0u8;
    for &b in s {
        if b.is_ascii_digit() {
            v = v.saturating_mul(10).saturating_add(b - b'0');
        }
    }
    v
}

/// Map qualifier bytes (currency code or entity identifier) to a compact deterministic ID.
pub fn qualifier_to_id(s: &[u8]) -> u16 {
    for (i, &c) in CURRENCIES.iter().enumerate() {
        if s == c.as_bytes() {
            return i as u16;
        }
    }
    // Check FXVol pair "USDXXX"
    if s.len() == 6 && &s[0..3] == b"USD" {
        for (i, &c) in CURRENCIES.iter().enumerate() {
            if &s[3..6] == c.as_bytes() {
                return i as u16;
            }
        }
    }
    // FNV-1a 16-bit folded ID for issuer/equity/commodity qualifiers
    let mut h: u32 = 2166136261;
    for &b in s {
        h ^= b as u32;
        h = h.wrapping_mul(16777619);
    }
    ((h ^ (h >> 16)) & 0xFFFF) as u16
}

fn parse_f64_fast(s: &[u8]) -> f64 {
    if let Ok(st) = core::str::from_utf8(s) {
        st.trim().parse::<f64>().unwrap_or(0.0)
    } else {
        0.0
    }
}

/// Parse CRIF CSV text using `csv_core::Reader` (zero-copy state machine).
pub fn parse_crif_csv(csv_text: &str) -> Vec<CrifRecord> {
    let mut reader = Reader::new();
    let bytes = csv_text.as_bytes();
    let mut pos = 0usize;
    let mut field_buf = [0u8; 64];
    let mut row_fields: SmallVec<[SmallVec<[u8; 24]>; 8]> = SmallVec::new();
    let mut records = Vec::with_capacity(512);
    let mut is_header = true;

    loop {
        let (res, nread, nwrite) = reader.read_field(&bytes[pos..], &mut field_buf);
        pos += nread;
        match res {
            ReadFieldResult::InputEmpty => break,
            ReadFieldResult::OutputFull => {}
            ReadFieldResult::Field { record_end } => {
                let mut f = SmallVec::<[u8; 24]>::new();
                f.extend_from_slice(&field_buf[..nwrite]);
                row_fields.push(f);
                if record_end {
                    if is_header {
                        is_header = false;
                    } else if row_fields.len() >= 7 {
                        if let Some(rt) = parse_risk_type(&row_fields[1]) {
                            records.push(CrifRecord {
                                product_class: parse_product_class(&row_fields[0]),
                                risk_type: rt,
                                qualifier_id: qualifier_to_id(&row_fields[2]),
                                bucket: parse_bucket(&row_fields[3]),
                                tenor_idx: parse_tenor(&row_fields[4]),
                                sub_curve: parse_subcurve(&row_fields[5]),
                                amount_usd: parse_f64_fast(&row_fields[6]),
                            });
                        }
                    }
                    row_fields.clear();
                }
            }
            ReadFieldResult::End => break,
        }
    }

    records
}

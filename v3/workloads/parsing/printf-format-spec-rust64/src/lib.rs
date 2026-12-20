#![no_std]

mod parser;
mod spec;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::Xxh3;

use crate::parser::parse_printf_format;
use crate::spec::*;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

static mut REPORT: ParseReport = ParseReport {
    specs: [FormatSpec::empty(); MAX_SPECS],
    spec_count: 0,
    arg_table: [ArgSlotKind::Empty; MAX_POS_ARGS],
    max_arg_slot: 0,
    literal_bytes: 0,
    error_mask: 0,
    error_count: 0,
};

fn hash_report(r: &ParseReport, hasher: &mut Xxh3) {
    let hdr = [
        r.spec_count as u32,
        r.max_arg_slot as u32,
        r.literal_bytes,
        r.error_mask,
        r.error_count,
    ];
    for v in hdr {
        hasher.update(&v.to_le_bytes());
    }
    for idx in 0..r.spec_count {
        let s = &r.specs[idx];
        hasher.update(&s.pos_index.to_le_bytes());
        hasher.update(&[s.flags.bits(), s.length as u8, s.conv as u8, s.upper as u8]);
        let (wk, wv) = match s.width {
            WidthPrec::None => (0u8, 0u32),
            WidthPrec::Explicit(v) => (1u8, v),
            WidthPrec::StarDirect => (2u8, 0u32),
            WidthPrec::StarPos(p) => (3u8, p as u32),
        };
        let (pk, pv) = match s.prec {
            WidthPrec::None => (0u8, 0u32),
            WidthPrec::Explicit(v) => (1u8, v),
            WidthPrec::StarDirect => (2u8, 0u32),
            WidthPrec::StarPos(p) => (3u8, p as u32),
        };
        hasher.update(&[wk, pk]);
        hasher.update(&wv.to_le_bytes());
        hasher.update(&pv.to_le_bytes());
    }
    for a in 0..r.max_arg_slot {
        hasher.update(&[r.arg_table[a] as u8]);
    }
}

const VALID_FORMATS: [&[u8]; 8] = [
    b"%2$08.3llx %1$s",
    b"%3$*1$.*2$Lf",
    b"row[%04zu]: id=%-12s val=%+08.2f ptr=%#010lx %%done",
    b"%1$s: %2$d/%3$d (%4$.1f%%) -> %5$#x",
    b"%*.*s | %hhd %hu %jd %td %n",
    b"addr=0x%016llX flags=%'#12o delta=%- +8.4a",
    b"%4$s %2$05d %1$zu %3$*5$.*6$g",
    b"ok: %1$d + %1$d = %2$d",
];

const INVALID_FORMATS: [(&[u8], u32); 5] = [
    (b"%2$d %d", ERR_MIXED_POS),
    (b"%1$d %3$s", ERR_POS_GAP),
    (b"%1$d %1$s", ERR_ARG_CONFLICT),
    (b"%#d", ERR_BAD_FLAG),
    (b"%Ls", ERR_BAD_LENGTH),
];

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let report = unsafe { &mut *core::ptr::addr_of_mut!(REPORT) };
    let mut hasher = Xxh3::new();

    // KAT 1: %2$08.3llx %1$s
    parse_printf_format(b"%2$08.3llx %1$s", report);
    if report.error_count != 0 || report.spec_count != 2 {
        return 0xDEAD0001;
    }
    let s0 = report.specs[0];
    if s0.pos_index != 2
        || !s0.flags.contains(PrintfFlags::ZERO_PAD)
        || s0.width != WidthPrec::Explicit(8)
        || s0.prec != WidthPrec::Explicit(3)
        || s0.length != LengthMod::Ll
        || s0.conv != ConvType::HexLower
    {
        return 0xDEAD0002;
    }
    hash_report(report, &mut hasher);

    // KAT 2: %3$*1$.*2$Lf
    parse_printf_format(b"%3$*1$.*2$Lf", report);
    if report.error_count != 0
        || report.max_arg_slot != 3
        || report.arg_table[0] != ArgSlotKind::StarInt
        || report.arg_table[1] != ArgSlotKind::StarInt
        || report.arg_table[2] != ArgSlotKind::LongDouble
    {
        return 0xDEAD0003;
    }
    hash_report(report, &mut hasher);

    // KAT 3: Validation error detection
    for (idx, (fmt, expected_err)) in INVALID_FORMATS.iter().enumerate() {
        parse_printf_format(fmt, report);
        if (report.error_mask & expected_err) == 0 {
            return 0xDEAD0010 + idx as u64;
        }
        hash_report(report, &mut hasher);
    }

    // Corpus sweeps
    for round in 0..32usize {
        let fmt = VALID_FORMATS[round % VALID_FORMATS.len()];
        parse_printf_format(fmt, report);
        if report.error_count != 0 {
            return 0xDEAD0100 + round as u64;
        }
        hash_report(report, &mut hasher);
    }

    hasher.digest()
}

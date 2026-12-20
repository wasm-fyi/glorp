use crate::spec::*;

fn is_digit(b: u8) -> bool {
    b >= b'0' && b <= b'9'
}

fn parse_uint(src: &[u8], i: &mut usize) -> u32 {
    let mut v: u32 = 0;
    while *i < src.len() && is_digit(src[*i]) {
        v = v.saturating_mul(10).saturating_add((src[*i] - b'0') as u32);
        *i += 1;
    }
    v
}

fn record_arg(report: &mut ParseReport, slot: usize, kind: ArgSlotKind) {
    if slot == 0 || slot > MAX_POS_ARGS {
        report.error_mask |= ERR_ARG_CONFLICT;
        report.error_count += 1;
        return;
    }
    let idx = slot - 1;
    if slot > report.max_arg_slot {
        report.max_arg_slot = slot;
    }
    let cur = report.arg_table[idx];
    if cur == ArgSlotKind::Empty {
        report.arg_table[idx] = kind;
    } else if cur != kind {
        report.error_mask |= ERR_ARG_CONFLICT;
        report.error_count += 1;
    }
}

fn validate_spec(spec: &FormatSpec, report: &mut ParseReport) {
    // Check '#' flag validity: only valid for o, x, X, a, A, e, E, f, F, g, G
    if spec.flags.contains(PrintfFlags::ALT_FORM) {
        match spec.conv {
            ConvType::Octal
            | ConvType::HexLower
            | ConvType::HexUpper
            | ConvType::FloatF
            | ConvType::FloatE
            | ConvType::FloatG
            | ConvType::FloatA => {}
            _ => {
                report.error_mask |= ERR_BAD_FLAG;
                report.error_count += 1;
            }
        }
    }

    // Check '0' flag validity: invalid on c, s, p, n
    if spec.flags.contains(PrintfFlags::ZERO_PAD) {
        match spec.conv {
            ConvType::Char | ConvType::Str | ConvType::Ptr | ConvType::Count => {
                report.error_mask |= ERR_BAD_FLAG;
                report.error_count += 1;
            }
            _ => {}
        }
    }

    // Check length modifier compatibility
    match spec.length {
        LengthMod::None => {}
        LengthMod::BigL => match spec.conv {
            ConvType::FloatF | ConvType::FloatE | ConvType::FloatG | ConvType::FloatA => {}
            _ => {
                report.error_mask |= ERR_BAD_LENGTH;
                report.error_count += 1;
            }
        },
        LengthMod::L => match spec.conv {
            ConvType::Signed
            | ConvType::Unsigned
            | ConvType::Octal
            | ConvType::HexLower
            | ConvType::HexUpper
            | ConvType::FloatF
            | ConvType::FloatE
            | ConvType::FloatG
            | ConvType::FloatA
            | ConvType::Char
            | ConvType::Str
            | ConvType::Count => {}
            _ => {
                report.error_mask |= ERR_BAD_LENGTH;
                report.error_count += 1;
            }
        },
        LengthMod::Hh | LengthMod::H | LengthMod::Ll | LengthMod::J | LengthMod::Z | LengthMod::T => {
            match spec.conv {
                ConvType::Signed
                | ConvType::Unsigned
                | ConvType::Octal
                | ConvType::HexLower
                | ConvType::HexUpper
                | ConvType::Count => {}
                _ => {
                    report.error_mask |= ERR_BAD_LENGTH;
                    report.error_count += 1;
                }
            }
        }
    }
}

pub fn parse_printf_format(fmt: &[u8], report: &mut ParseReport) {
    report.spec_count = 0;
    report.max_arg_slot = 0;
    report.literal_bytes = 0;
    report.error_mask = 0;
    report.error_count = 0;
    for slot in report.arg_table.iter_mut() {
        *slot = ArgSlotKind::Empty;
    }

    let mut seen_pos = false;
    let mut seen_seq = false;
    let mut next_seq_slot: usize = 1;

    let mut i = 0;
    let n = fmt.len();
    while i < n {
        if fmt[i] != b'%' {
            report.literal_bytes += 1;
            i += 1;
            continue;
        }
        i += 1;
        if i >= n {
            report.error_mask |= ERR_TRUNCATED;
            report.error_count += 1;
            break;
        }
        if fmt[i] == b'%' {
            report.literal_bytes += 1;
            i += 1;
            continue;
        }

        let mut spec = FormatSpec::empty();

        // 1. Optional positional index `n$`
        if i < n && is_digit(fmt[i]) && fmt[i] != b'0' {
            let save = i;
            let num = parse_uint(fmt, &mut i);
            if i < n && fmt[i] == b'$' {
                i += 1;
                spec.pos_index = num as u16;
                seen_pos = true;
            } else {
                i = save;
            }
        }

        // 2. Flags: '#', '0', '-', ' ', '+', '\''
        while i < n {
            match fmt[i] {
                b'#' => spec.flags.insert(PrintfFlags::ALT_FORM),
                b'0' => spec.flags.insert(PrintfFlags::ZERO_PAD),
                b'-' => spec.flags.insert(PrintfFlags::LEFT),
                b' ' => spec.flags.insert(PrintfFlags::SPACE),
                b'+' => spec.flags.insert(PrintfFlags::PLUS),
                b'\'' => spec.flags.insert(PrintfFlags::GROUP),
                _ => break,
            }
            i += 1;
        }
        // '-' overrides '0'; '+' overrides ' '
        if spec.flags.contains(PrintfFlags::LEFT) {
            spec.flags.remove(PrintfFlags::ZERO_PAD);
        }
        if spec.flags.contains(PrintfFlags::PLUS) {
            spec.flags.remove(PrintfFlags::SPACE);
        }

        // 3. Width: `*`, `*m$`, or digits
        if i < n && fmt[i] == b'*' {
            i += 1;
            if i < n && is_digit(fmt[i]) && fmt[i] != b'0' {
                let save = i;
                let wpos = parse_uint(fmt, &mut i);
                if i < n && fmt[i] == b'$' {
                    i += 1;
                    spec.width = WidthPrec::StarPos(wpos as u16);
                    seen_pos = true;
                    record_arg(report, wpos as usize, ArgSlotKind::StarInt);
                } else {
                    i = save;
                    spec.width = WidthPrec::StarDirect;
                    seen_seq = true;
                    record_arg(report, next_seq_slot, ArgSlotKind::StarInt);
                    next_seq_slot += 1;
                }
            } else {
                spec.width = WidthPrec::StarDirect;
                seen_seq = true;
                record_arg(report, next_seq_slot, ArgSlotKind::StarInt);
                next_seq_slot += 1;
            }
        } else if i < n && is_digit(fmt[i]) {
            let w = parse_uint(fmt, &mut i);
            spec.width = WidthPrec::Explicit(w);
        }

        // 4. Precision: `.`, `.*`, `.*m$`, `.digits`
        if i < n && fmt[i] == b'.' {
            i += 1;
            if i < n && fmt[i] == b'*' {
                i += 1;
                if i < n && is_digit(fmt[i]) && fmt[i] != b'0' {
                    let save = i;
                    let ppos = parse_uint(fmt, &mut i);
                    if i < n && fmt[i] == b'$' {
                        i += 1;
                        spec.prec = WidthPrec::StarPos(ppos as u16);
                        seen_pos = true;
                        record_arg(report, ppos as usize, ArgSlotKind::StarInt);
                    } else {
                        i = save;
                        spec.prec = WidthPrec::StarDirect;
                        seen_seq = true;
                        record_arg(report, next_seq_slot, ArgSlotKind::StarInt);
                        next_seq_slot += 1;
                    }
                } else {
                    spec.prec = WidthPrec::StarDirect;
                    seen_seq = true;
                    record_arg(report, next_seq_slot, ArgSlotKind::StarInt);
                    next_seq_slot += 1;
                }
            } else if i < n && is_digit(fmt[i]) {
                let p = parse_uint(fmt, &mut i);
                spec.prec = WidthPrec::Explicit(p);
            } else {
                spec.prec = WidthPrec::Explicit(0);
            }
        }

        // 5. Length modifier
        if i < n {
            match fmt[i] {
                b'h' => {
                    i += 1;
                    if i < n && fmt[i] == b'h' {
                        i += 1;
                        spec.length = LengthMod::Hh;
                    } else {
                        spec.length = LengthMod::H;
                    }
                }
                b'l' => {
                    i += 1;
                    if i < n && fmt[i] == b'l' {
                        i += 1;
                        spec.length = LengthMod::Ll;
                    } else {
                        spec.length = LengthMod::L;
                    }
                }
                b'j' => { i += 1; spec.length = LengthMod::J; }
                b'z' => { i += 1; spec.length = LengthMod::Z; }
                b't' => { i += 1; spec.length = LengthMod::T; }
                b'L' => { i += 1; spec.length = LengthMod::BigL; }
                _ => {}
            }
        }

        // 6. Conversion specifier
        if i >= n {
            report.error_mask |= ERR_TRUNCATED;
            report.error_count += 1;
            break;
        }
        let ch = fmt[i];
        i += 1;
        match ch {
            b'd' | b'i' => spec.conv = ConvType::Signed,
            b'u' => spec.conv = ConvType::Unsigned,
            b'o' => spec.conv = ConvType::Octal,
            b'x' => spec.conv = ConvType::HexLower,
            b'X' => { spec.conv = ConvType::HexUpper; spec.upper = true; }
            b'f' | b'F' => { spec.conv = ConvType::FloatF; spec.upper = ch == b'F'; }
            b'e' | b'E' => { spec.conv = ConvType::FloatE; spec.upper = ch == b'E'; }
            b'g' | b'G' => { spec.conv = ConvType::FloatG; spec.upper = ch == b'G'; }
            b'a' | b'A' => { spec.conv = ConvType::FloatA; spec.upper = ch == b'A'; }
            b'c' => spec.conv = ConvType::Char,
            b's' => spec.conv = ConvType::Str,
            b'p' => spec.conv = ConvType::Ptr,
            b'n' => spec.conv = ConvType::Count,
            _ => {
                report.error_mask |= ERR_UNKNOWN_CONV;
                report.error_count += 1;
                continue;
            }
        }

        if spec.pos_index > 0 {
            record_arg(report, spec.pos_index as usize, spec.expected_arg_kind());
        } else {
            seen_seq = true;
            record_arg(report, next_seq_slot, spec.expected_arg_kind());
            next_seq_slot += 1;
        }

        validate_spec(&spec, report);
        if report.spec_count < MAX_SPECS {
            report.specs[report.spec_count] = spec;
            report.spec_count += 1;
        }
    }

    if seen_pos && seen_seq {
        report.error_mask |= ERR_MIXED_POS;
        report.error_count += 1;
    }
    for s in 0..report.max_arg_slot {
        if report.arg_table[s] == ArgSlotKind::Empty {
            report.error_mask |= ERR_POS_GAP;
            report.error_count += 1;
            break;
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum BidiClass {
    L,
    R,
    AL,
    EN,
    ES,
    ET,
    AN,
    CS,
    NSM,
    BN,
    B,
    S,
    WS,
    ON,
    LRE,
    LRO,
    RLE,
    RLO,
    PDF,
    LRI,
    RLI,
    FSI,
    PDI,
}

impl BidiClass {
    #[inline(always)]
    pub fn is_isolate_initiator(self) -> bool {
        matches!(self, BidiClass::LRI | BidiClass::RLI | BidiClass::FSI)
    }

    #[inline(always)]
    pub fn is_explicit_or_bn(self) -> bool {
        matches!(
            self,
            BidiClass::LRE
                | BidiClass::LRO
                | BidiClass::RLE
                | BidiClass::RLO
                | BidiClass::PDF
                | BidiClass::BN
        )
    }

    #[inline(always)]
    pub fn is_neutral_or_isolate(self) -> bool {
        matches!(
            self,
            BidiClass::B
                | BidiClass::S
                | BidiClass::WS
                | BidiClass::ON
                | BidiClass::LRI
                | BidiClass::RLI
                | BidiClass::FSI
                | BidiClass::PDI
        )
    }
}

/// Codepoint Bidi_Class lookup covering ASCII, Latin, Hebrew, Arabic, Syriac,
/// Thaana, NKo, combining marks, directional isolates/embeddings, and symbols.
pub fn bidi_class(cp: u32) -> BidiClass {
    // Explicit directional formatting & isolate characters
    match cp {
        0x0009 | 0x000B | 0x001F => return BidiClass::S,
        0x000A | 0x000D | 0x001C..=0x001E | 0x0085 | 0x2029 => return BidiClass::B,
        0x000C | 0x0020 | 0x1680 | 0x2000..=0x200A | 0x2028 | 0x205F | 0x3000 => {
            return BidiClass::WS
        }
        0x0000..=0x0008 | 0x000E..=0x001B | 0x007F..=0x0084 | 0x0086..=0x009F => {
            return BidiClass::BN
        }
        0x200B..=0x200D | 0x2060..=0x2064 | 0xFEFF => return BidiClass::BN,
        0x200E => return BidiClass::L,  // LRM
        0x200F => return BidiClass::R,  // RLM
        0x061C => return BidiClass::AL, // ALM
        0x202A => return BidiClass::LRE,
        0x202B => return BidiClass::RLE,
        0x202C => return BidiClass::PDF,
        0x202D => return BidiClass::LRO,
        0x202E => return BidiClass::RLO,
        0x2066 => return BidiClass::LRI,
        0x2067 => return BidiClass::RLI,
        0x2068 => return BidiClass::FSI,
        0x2069 => return BidiClass::PDI,
        _ => {}
    }

    // ASCII fast path
    if cp < 0x0080 {
        return match cp {
            0x0023 | 0x0024 | 0x0025 => BidiClass::ET, // #, $, %
            0x002B | 0x002D => BidiClass::ES,          // +, -
            0x002C | 0x002E | 0x002F | 0x003A => BidiClass::CS, // , . / :
            0x0030..=0x0039 => BidiClass::EN,          // 0..9
            0x0041..=0x005A | 0x0061..=0x007A => BidiClass::L,
            _ => BidiClass::ON,
        };
    }

    match cp {
        // Latin-1 / Extended Latin / Greek / Cyrillic
        0x00A0 => BidiClass::CS, // NBSP
        0x00A2..=0x00A5 | 0x00B0 | 0x00B1 => {
            if cp == 0x00B1 { BidiClass::ET } else { BidiClass::ET }
        }
        0x00AA | 0x00B5 | 0x00BA | 0x00C0..=0x00D6 | 0x00D8..=0x00F6 | 0x00F8..=0x02AF => {
            BidiClass::L
        }
        0x0300..=0x036F => BidiClass::NSM,
        0x0370..=0x0482 | 0x048A..=0x052F => BidiClass::L,
        0x0483..=0x0489 => BidiClass::NSM,

        // Hebrew block (U+0590..U+05FF)
        0x0591..=0x05BD | 0x05BF | 0x05C1..=0x05C2 | 0x05C4..=0x05C5 | 0x05C7 => BidiClass::NSM,
        0x05BE | 0x05C0 | 0x05C3 | 0x05C6 | 0x05D0..=0x05F4 => BidiClass::R,

        // Arabic block (U+0600..U+06FF)
        0x0600..=0x0605 | 0x06DD => BidiClass::AN,
        0x0609..=0x060A | 0x066A => BidiClass::ET,
        0x060C => BidiClass::CS,
        0x0610..=0x061A | 0x064B..=0x065F | 0x0670 | 0x06D6..=0x06DC | 0x06DF..=0x06E4 | 0x06E7..=0x06E8 | 0x06EA..=0x06ED => {
            BidiClass::NSM
        }
        0x0660..=0x0669 | 0x066B..=0x066C => BidiClass::AN,
        0x06F0..=0x06F9 => BidiClass::EN,
        0x0608 | 0x060B | 0x060D | 0x061B..=0x064A | 0x066D..=0x066F | 0x0671..=0x06D5 => {
            BidiClass::AL
        }

        // Syriac, Thaana, NKo
        0x0700..=0x074F => {
            if matches!(cp, 0x0711 | 0x0730..=0x074A) { BidiClass::NSM } else { BidiClass::AL }
        }
        0x0780..=0x07BF => {
            if cp >= 0x07A6 && cp <= 0x07B0 { BidiClass::NSM } else { BidiClass::AL }
        }
        0x07C0..=0x07FF => {
            if cp >= 0x07EB && cp <= 0x07F3 { BidiClass::NSM } else { BidiClass::R }
        }

        // Currency symbols, math, brackets, general punctuation
        0x20A0..=0x20CF => BidiClass::ET,
        0x20D0..=0x20FF => BidiClass::NSM,
        0x2212 => BidiClass::ES, // MINUS SIGN
        0x2010..=0x2027 | 0x2030..=0x205E | 0x2190..=0x2BFF | 0x3001..=0x3020 => BidiClass::ON,
        0xFB1D..=0xFB4F => BidiClass::R,  // Hebrew presentation forms
        0xFB50..=0xFDFF | 0xFE70..=0xFEFE => BidiClass::AL, // Arabic presentation forms
        0xFF0B | 0xFF0D => BidiClass::ES,
        0xFF0C | 0xFF0E | 0xFF0F | 0xFF1A => BidiClass::CS,
        0xFF10..=0xFF19 => BidiClass::EN,
        _ => BidiClass::L,
    }
}

/// Canonical paired bracket entry for UAX #9 N0.
/// Returns (canonical_paired_codepoint, is_opening).
pub fn bracket_pair(cp: u32) -> Option<(u32, bool)> {
    match cp {
        0x0028 => Some((0x0029, true)),  // (
        0x0029 => Some((0x0028, false)), // )
        0x005B => Some((0x005D, true)),  // [
        0x005D => Some((0x005B, false)), // ]
        0x007B => Some((0x007D, true)),  // {
        0x007D => Some((0x007B, false)), // }
        0x2045 => Some((0x2046, true)),  // ⁅
        0x2046 => Some((0x2045, false)), // ⁆
        0x2329 | 0x3008 => Some((0x3009, true)),  // 〈 (canonical equivalence per UAX #9)
        0x232A | 0x3009 => Some((0x3008, false)), // 〉
        0x27E8 => Some((0x27E9, true)),  // ⟨
        0x27E9 => Some((0x27E8, false)), // ⟩
        0x300C => Some((0x300D, true)),  // 「
        0x300D => Some((0x300C, false)), // 」
        0x300E => Some((0x300F, true)),  // 『
        0x300F => Some((0x300E, false)), // 』
        0xFF08 => Some((0xFF09, true)),  // （
        0xFF09 => Some((0xFF08, false)), // ）
        0xFF3B => Some((0xFF3D, true)),  // ［
        0xFF3D => Some((0xFF3B, false)), // ］
        0xFF5B => Some((0xFF5D, true)),  // ｛
        0xFF5D => Some((0xFF5B, false)), // ｝
        _ => None,
    }
}

/// UAX #9 L4 Bidi_Mirrored glyph mapping.
pub fn bidi_mirror(cp: u32) -> u32 {
    match cp {
        0x0028 => 0x0029,
        0x0029 => 0x0028,
        0x003C => 0x003E, // < >
        0x003E => 0x003C,
        0x005B => 0x005D,
        0x005D => 0x005B,
        0x007B => 0x007D,
        0x007D => 0x007B,
        0x00AB => 0x00BB, // « »
        0x00BB => 0x00AB,
        0x2039 => 0x203A, // ‹ ›
        0x203A => 0x2039,
        0x2045 => 0x2046,
        0x2046 => 0x2045,
        0x2264 => 0x2265, // ≤ ≥
        0x2265 => 0x2264,
        0x2329 => 0x232A,
        0x232A => 0x2329,
        0x27E8 => 0x27E9,
        0x27E9 => 0x27E8,
        0x3008 => 0x3009,
        0x3009 => 0x3008,
        0x300C => 0x300D,
        0x300D => 0x300C,
        0x300E => 0x300F,
        0x300F => 0x300E,
        0xFF08 => 0xFF09,
        0xFF09 => 0xFF08,
        0xFF3B => 0xFF3D,
        0xFF3D => 0xFF3B,
        0xFF5B => 0xFF5D,
        0xFF5D => 0xFF5B,
        _ => cp,
    }
}

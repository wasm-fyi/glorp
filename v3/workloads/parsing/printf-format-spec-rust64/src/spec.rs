use bitflags::bitflags;

bitflags! {
    #[derive(Clone, Copy, PartialEq, Eq)]
    pub struct PrintfFlags: u8 {
        const ALT_FORM  = 1 << 0; // '#'
        const ZERO_PAD  = 1 << 1; // '0'
        const LEFT      = 1 << 2; // '-'
        const SPACE     = 1 << 3; // ' '
        const PLUS      = 1 << 4; // '+'
        const GROUP     = 1 << 5; // '\''
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum LengthMod {
    None = 0,
    Hh = 1,
    H = 2,
    L = 3,
    Ll = 4,
    J = 5,
    Z = 6,
    T = 7,
    BigL = 8,
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ConvType {
    Signed = 1,   // d, i
    Unsigned = 2, // u
    Octal = 3,    // o
    HexLower = 4, // x
    HexUpper = 5, // X
    FloatF = 6,   // f, F
    FloatE = 7,   // e, E
    FloatG = 8,   // g, G
    FloatA = 9,   // a, A
    Char = 10,    // c
    Str = 11,     // s
    Ptr = 12,     // p
    Count = 13,   // n
    Percent = 14, // %
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum WidthPrec {
    None,
    Explicit(u32),
    StarDirect,
    StarPos(u16),
}

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum ArgSlotKind {
    Empty = 0,
    Int = 1,
    UInt = 2,
    LongInt = 3,
    LongLongInt = 4,
    Double = 5,
    LongDouble = 6,
    Ptr = 7,
    IntPtr = 8,
    StarInt = 9,
}

#[derive(Clone, Copy)]
pub struct FormatSpec {
    pub pos_index: u16, // 0 = non-positional, 1.. = POSIX $ index
    pub flags: PrintfFlags,
    pub width: WidthPrec,
    pub prec: WidthPrec,
    pub length: LengthMod,
    pub conv: ConvType,
    pub upper: bool,
}

impl FormatSpec {
    pub const fn empty() -> Self {
        Self {
            pos_index: 0,
            flags: PrintfFlags::empty(),
            width: WidthPrec::None,
            prec: WidthPrec::None,
            length: LengthMod::None,
            conv: ConvType::Percent,
            upper: false,
        }
    }

    pub fn expected_arg_kind(&self) -> ArgSlotKind {
        match self.conv {
            ConvType::Percent => ArgSlotKind::Empty,
            ConvType::Signed | ConvType::Char => match self.length {
                LengthMod::L => ArgSlotKind::LongInt,
                LengthMod::Ll | LengthMod::J => ArgSlotKind::LongLongInt,
                _ => ArgSlotKind::Int,
            },
            ConvType::Unsigned | ConvType::Octal | ConvType::HexLower | ConvType::HexUpper => {
                match self.length {
                    LengthMod::L | LengthMod::Z => ArgSlotKind::LongInt,
                    LengthMod::Ll | LengthMod::J => ArgSlotKind::LongLongInt,
                    _ => ArgSlotKind::UInt,
                }
            }
            ConvType::FloatF | ConvType::FloatE | ConvType::FloatG | ConvType::FloatA => {
                if self.length == LengthMod::BigL {
                    ArgSlotKind::LongDouble
                } else {
                    ArgSlotKind::Double
                }
            }
            ConvType::Str | ConvType::Ptr => ArgSlotKind::Ptr,
            ConvType::Count => ArgSlotKind::IntPtr,
        }
    }
}

pub const MAX_SPECS: usize = 32;
pub const MAX_POS_ARGS: usize = 32;

pub struct ParseReport {
    pub specs: [FormatSpec; MAX_SPECS],
    pub spec_count: usize,
    pub arg_table: [ArgSlotKind; MAX_POS_ARGS],
    pub max_arg_slot: usize,
    pub literal_bytes: u32,
    pub error_mask: u32,
    pub error_count: u32,
}

pub const ERR_TRUNCATED: u32 = 1 << 0;
pub const ERR_MIXED_POS: u32 = 1 << 1;
pub const ERR_POS_GAP: u32 = 1 << 2;
pub const ERR_ARG_CONFLICT: u32 = 1 << 3;
pub const ERR_BAD_FLAG: u32 = 1 << 4;
pub const ERR_BAD_LENGTH: u32 = 1 << 5;
pub const ERR_UNKNOWN_CONV: u32 = 1 << 6;

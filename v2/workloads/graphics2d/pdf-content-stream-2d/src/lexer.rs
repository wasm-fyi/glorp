use smallvec::SmallVec;

pub type NameBuf = SmallVec<[u8; 16]>;

#[derive(Clone, Debug)]
pub enum PdfVal {
    Number(f32),
    Name(NameBuf),
    Str(Vec<u8>),
    Array(Vec<PdfVal>),
    Dict(Vec<(NameBuf, PdfVal)>),
}

impl PdfVal {
    #[inline]
    pub fn as_f32(&self) -> Option<f32> {
        match self {
            PdfVal::Number(v) => Some(*v),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Op {
    // Graphics state
    Save,      // q
    Restore,   // Q
    Concat,    // cm
    LineWidth, // w
    LineCap,   // J
    LineJoin,  // j
    MiterLimit,// M
    Dash,      // d
    ExtGState, // gs
    // Color
    FillRgb,   // rg
    StrokeRgb, // RG
    FillCmyk,  // k
    StrokeCmyk,// K
    FillGray,  // g
    StrokeGray,// G
    // Path construction
    MoveTo,    // m
    LineTo,    // l
    CurveTo,   // c
    CurveV,    // v
    CurveY,    // y
    ClosePath, // h
    Rect,      // re
    // Path painting
    Stroke,          // S
    CloseStroke,     // s
    FillNonZero,     // f / F
    FillEvenOdd,     // f*
    FillStrokeNZ,    // B
    FillStrokeEO,    // B*
    CloseFillStrokeNZ,// b
    CloseFillStrokeEO,// b*
    EndPath,         // n
    // Clipping
    ClipNZ, // W
    ClipEO, // W*
    // Text object & state
    BeginText,  // BT
    EndText,    // ET
    TextFont,   // Tf
    TextMatrix, // Tm
    TextMove,   // Td
    TextMoveSet,// TD
    TextLeading,// TL
    TextNextLn, // T*
    CharSpace,  // Tc
    WordSpace,  // Tw
    HorizScale, // Tz
    TextRise,   // Ts
    TextRender, // Tr
    ShowText,   // Tj
    ShowArray,  // TJ
    NextShow,   // '
    NextShowSp, // "
    // XObject
    DoXObject, // Do
    Unknown,
}

#[derive(Clone, Debug)]
pub enum Token {
    Val(PdfVal),
    Op(Op),
}

pub struct Lexer<'a> {
    src: &'a [u8],
    pos: usize,
}

impl<'a> Lexer<'a> {
    pub fn new(src: &'a [u8]) -> Self {
        Self { src, pos: 0 }
    }

    #[inline]
    fn is_ws(b: u8) -> bool {
        matches!(b, b' ' | b'\t' | b'\r' | b'\n' | 0x0C | 0x00)
    }

    #[inline]
    fn is_delim(b: u8) -> bool {
        matches!(
            b,
            b'(' | b')' | b'<' | b'>' | b'[' | b']' | b'{' | b'}' | b'/' | b'%'
        )
    }

    fn skip_ws_and_comments(&mut self) {
        while self.pos < self.src.len() {
            let b = self.src[self.pos];
            if Self::is_ws(b) {
                self.pos += 1;
            } else if b == b'%' {
                self.pos += 1;
                while self.pos < self.src.len() && self.src[self.pos] != b'\n' && self.src[self.pos] != b'\r' {
                    self.pos += 1;
                }
            } else {
                break;
            }
        }
    }

    fn read_word(&mut self) -> &'a [u8] {
        let start = self.pos;
        while self.pos < self.src.len() {
            let b = self.src[self.pos];
            if Self::is_ws(b) || Self::is_delim(b) {
                break;
            }
            self.pos += 1;
        }
        &self.src[start..self.pos]
    }

    fn parse_literal_string(&mut self) -> Vec<u8> {
        self.pos += 1; // skip '('
        let mut out = Vec::with_capacity(32);
        let mut depth = 1usize;
        while self.pos < self.src.len() && depth > 0 {
            let b = self.src[self.pos];
            self.pos += 1;
            match b {
                b'(' => {
                    depth += 1;
                    out.push(b'(');
                }
                b')' => {
                    depth -= 1;
                    if depth > 0 {
                        out.push(b')');
                    }
                }
                b'\\' => {
                    if self.pos >= self.src.len() {
                        break;
                    }
                    let esc = self.src[self.pos];
                    self.pos += 1;
                    match esc {
                        b'n' => out.push(b'\n'),
                        b'r' => out.push(b'\r'),
                        b't' => out.push(b'\t'),
                        b'b' => out.push(0x08),
                        b'f' => out.push(0x0C),
                        b'(' | b')' | b'\\' => out.push(esc),
                        b'\r' => {
                            if self.pos < self.src.len() && self.src[self.pos] == b'\n' {
                                self.pos += 1;
                            }
                        }
                        b'\n' => {}
                        b'0'..=b'7' => {
                            let mut val = esc - b'0';
                            for _ in 0..2 {
                                if self.pos < self.src.len()
                                    && (b'0'..=b'7').contains(&self.src[self.pos])
                                {
                                    val = (val << 3) | (self.src[self.pos] - b'0');
                                    self.pos += 1;
                                } else {
                                    break;
                                }
                            }
                            out.push(val);
                        }
                        other => out.push(other),
                    }
                }
                other => out.push(other),
            }
        }
        out
    }

    fn parse_hex_string(&mut self) -> Vec<u8> {
        self.pos += 1; // skip '<'
        let mut out = Vec::with_capacity(16);
        let mut hi: Option<u8> = None;
        while self.pos < self.src.len() {
            let b = self.src[self.pos];
            self.pos += 1;
            if b == b'>' {
                break;
            }
            if Self::is_ws(b) {
                continue;
            }
            let nib = match b {
                b'0'..=b'9' => b - b'0',
                b'a'..=b'f' => b - b'a' + 10,
                b'A'..=b'F' => b - b'A' + 10,
                _ => 0,
            };
            if let Some(h) = hi.take() {
                out.push((h << 4) | nib);
            } else {
                hi = Some(nib);
            }
        }
        if let Some(h) = hi {
            out.push(h << 4);
        }
        out
    }

    fn parse_array(&mut self) -> Vec<PdfVal> {
        self.pos += 1; // skip '['
        let mut arr = Vec::new();
        loop {
            self.skip_ws_and_comments();
            if self.pos >= self.src.len() {
                break;
            }
            if self.src[self.pos] == b']' {
                self.pos += 1;
                break;
            }
            if let Some(Token::Val(v)) = self.next_token() {
                arr.push(v);
            } else {
                break;
            }
        }
        arr
    }

    fn parse_dict(&mut self) -> Vec<(NameBuf, PdfVal)> {
        self.pos += 2; // skip '<<'
        let mut entries = Vec::new();
        loop {
            self.skip_ws_and_comments();
            if self.pos + 1 < self.src.len()
                && self.src[self.pos] == b'>'
                && self.src[self.pos + 1] == b'>'
            {
                self.pos += 2;
                break;
            }
            if self.pos >= self.src.len() {
                break;
            }
            let key = match self.next_token() {
                Some(Token::Val(PdfVal::Name(n))) => n,
                _ => break,
            };
            let val = match self.next_token() {
                Some(Token::Val(v)) => v,
                _ => break,
            };
            entries.push((key, val));
        }
        entries
    }

    fn parse_number(w: &[u8]) -> Option<f32> {
        if w.is_empty() {
            return None;
        }
        let mut idx = 0;
        let mut neg = false;
        if w[0] == b'-' {
            neg = true;
            idx = 1;
        } else if w[0] == b'+' {
            idx = 1;
        }
        if idx >= w.len() {
            return None;
        }
        let mut int_part: f64 = 0.0;
        let mut frac_part: f64 = 0.0;
        let mut frac_div: f64 = 1.0;
        let mut seen_digit = false;
        let mut seen_dot = false;
        while idx < w.len() {
            let b = w[idx];
            if b.is_ascii_digit() {
                seen_digit = true;
                let d = (b - b'0') as f64;
                if !seen_dot {
                    int_part = int_part * 10.0 + d;
                } else {
                    frac_part = frac_part * 10.0 + d;
                    frac_div *= 10.0;
                }
            } else if b == b'.' && !seen_dot {
                seen_dot = true;
            } else {
                return None;
            }
            idx += 1;
        }
        if !seen_digit {
            return None;
        }
        let val = int_part + frac_part / frac_div;
        Some(if neg { -(val as f32) } else { val as f32 })
    }

    fn decode_op(w: &[u8]) -> Op {
        match w {
            b"q" => Op::Save,
            b"Q" => Op::Restore,
            b"cm" => Op::Concat,
            b"w" => Op::LineWidth,
            b"J" => Op::LineCap,
            b"j" => Op::LineJoin,
            b"M" => Op::MiterLimit,
            b"d" => Op::Dash,
            b"gs" => Op::ExtGState,
            b"rg" => Op::FillRgb,
            b"RG" => Op::StrokeRgb,
            b"k" => Op::FillCmyk,
            b"K" => Op::StrokeCmyk,
            b"g" => Op::FillGray,
            b"G" => Op::StrokeGray,
            b"m" => Op::MoveTo,
            b"l" => Op::LineTo,
            b"c" => Op::CurveTo,
            b"v" => Op::CurveV,
            b"y" => Op::CurveY,
            b"h" => Op::ClosePath,
            b"re" => Op::Rect,
            b"S" => Op::Stroke,
            b"s" => Op::CloseStroke,
            b"f" | b"F" => Op::FillNonZero,
            b"f*" => Op::FillEvenOdd,
            b"B" => Op::FillStrokeNZ,
            b"B*" => Op::FillStrokeEO,
            b"b" => Op::CloseFillStrokeNZ,
            b"b*" => Op::CloseFillStrokeEO,
            b"n" => Op::EndPath,
            b"W" => Op::ClipNZ,
            b"W*" => Op::ClipEO,
            b"BT" => Op::BeginText,
            b"ET" => Op::EndText,
            b"Tf" => Op::TextFont,
            b"Tm" => Op::TextMatrix,
            b"Td" => Op::TextMove,
            b"TD" => Op::TextMoveSet,
            b"TL" => Op::TextLeading,
            b"T*" => Op::TextNextLn,
            b"Tc" => Op::CharSpace,
            b"Tw" => Op::WordSpace,
            b"Tz" => Op::HorizScale,
            b"Ts" => Op::TextRise,
            b"Tr" => Op::TextRender,
            b"Tj" => Op::ShowText,
            b"TJ" => Op::ShowArray,
            b"'" => Op::NextShow,
            b"\"" => Op::NextShowSp,
            b"Do" => Op::DoXObject,
            _ => Op::Unknown,
        }
    }

    pub fn next_token(&mut self) -> Option<Token> {
        self.skip_ws_and_comments();
        if self.pos >= self.src.len() {
            return None;
        }
        let b = self.src[self.pos];
        match b {
            b'/' => {
                self.pos += 1;
                let w = self.read_word();
                let mut nb = NameBuf::new();
                nb.extend_from_slice(w);
                Some(Token::Val(PdfVal::Name(nb)))
            }
            b'(' => Some(Token::Val(PdfVal::Str(self.parse_literal_string()))),
            b'<' => {
                if self.pos + 1 < self.src.len() && self.src[self.pos + 1] == b'<' {
                    Some(Token::Val(PdfVal::Dict(self.parse_dict())))
                } else {
                    Some(Token::Val(PdfVal::Str(self.parse_hex_string())))
                }
            }
            b'[' => Some(Token::Val(PdfVal::Array(self.parse_array()))),
            _ => {
                let w = self.read_word();
                if w.is_empty() {
                    self.pos += 1;
                    return self.next_token();
                }
                if let Some(num) = Self::parse_number(w) {
                    Some(Token::Val(PdfVal::Number(num)))
                } else {
                    Some(Token::Op(Self::decode_op(w)))
                }
            }
        }
    }
}

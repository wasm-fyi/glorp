#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Utf8Error {
    InvalidByte,
    Truncated,
}

/// Incremental streaming UTF-8 validator per RFC 3629 (rejects surrogates, overlongs, >U+10FFFF).
#[derive(Clone, Copy, Debug)]
pub struct Utf8Validator {
    codepoint: u32,
    remaining: u8,
    min_cp: u32,
}

impl Utf8Validator {
    pub const fn new() -> Self {
        Self {
            codepoint: 0,
            remaining: 0,
            min_cp: 0,
        }
    }

    pub fn reset(&mut self) {
        self.codepoint = 0;
        self.remaining = 0;
        self.min_cp = 0;
    }

    pub fn feed(&mut self, bytes: &[u8]) -> Result<(), Utf8Error> {
        for &b in bytes {
            if self.remaining == 0 {
                if b <= 0x7F {
                    continue;
                } else if (0xC2..=0xDF).contains(&b) {
                    self.codepoint = (b & 0x1F) as u32;
                    self.remaining = 1;
                    self.min_cp = 0x80;
                } else if (0xE0..=0xEF).contains(&b) {
                    self.codepoint = (b & 0x0F) as u32;
                    self.remaining = 2;
                    self.min_cp = 0x800;
                } else if (0xF0..=0xF4).contains(&b) {
                    self.codepoint = (b & 0x07) as u32;
                    self.remaining = 3;
                    self.min_cp = 0x1_0000;
                } else {
                    return Err(Utf8Error::InvalidByte);
                }
            } else {
                if (b & 0xC0) != 0x80 {
                    return Err(Utf8Error::InvalidByte);
                }
                self.codepoint = (self.codepoint << 6) | ((b & 0x3F) as u32);
                self.remaining -= 1;
                if self.remaining == 0 {
                    let cp = self.codepoint;
                    if cp < self.min_cp || cp > 0x10_FFFF || (0xD800..=0xDFFF).contains(&cp) {
                        return Err(Utf8Error::InvalidByte);
                    }
                }
            }
        }
        Ok(())
    }

    pub fn finish(&self) -> Result<(), Utf8Error> {
        if self.remaining == 0 {
            Ok(())
        } else {
            Err(Utf8Error::Truncated)
        }
    }
}

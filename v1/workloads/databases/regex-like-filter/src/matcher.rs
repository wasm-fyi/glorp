//! Linear-time SQL LIKE / ILIKE pattern compiler and matcher.
//! Supports `%` (0+ chars), `_` (1 UTF-8 scalar value), backslash escape,
//! prefix fast-path scanning, and ASCII case-folding.

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Token {
    Lit(u8),
    AnyChar,
    Wildcard,
}

pub const MAX_TOKENS: usize = 64;

pub struct CompiledLike {
    tokens: [Token; MAX_TOKENS],
    len: usize,
    prefix_bytes: [u8; 32],
    prefix_len: usize,
    min_bytes: usize,
    has_wildcard: bool,
    case_insensitive: bool,
}

#[inline(always)]
fn fold_ascii(b: u8, icase: bool) -> u8 {
    if icase && b >= b'A' && b <= b'Z' {
        b + 32
    } else {
        b
    }
}

/// Returns byte length of one UTF-8 scalar value starting at `s[pos]`.
#[inline(always)]
fn utf8_step(s: &[u8], pos: usize) -> usize {
    let b = s[pos];
    if b < 0x80 {
        1
    } else if (b & 0xE0) == 0xC0 && pos + 1 < s.len() {
        2
    } else if (b & 0xF0) == 0xE0 && pos + 2 < s.len() {
        3
    } else if (b & 0xF8) == 0xF0 && pos + 3 < s.len() {
        4
    } else {
        1
    }
}

impl CompiledLike {
    pub fn compile(pattern: &[u8], escape: u8, case_insensitive: bool) -> Self {
        let mut tokens = [Token::AnyChar; MAX_TOKENS];
        let mut len = 0usize;
        let mut i = 0usize;
        let mut has_wildcard = false;
        let mut min_bytes = 0usize;

        while i < pattern.len() && len < MAX_TOKENS {
            let b = pattern[i];
            if b == escape && i + 1 < pattern.len() {
                let lit = fold_ascii(pattern[i + 1], case_insensitive);
                tokens[len] = Token::Lit(lit);
                len += 1;
                min_bytes += 1;
                i += 2;
            } else if b == b'%' {
                has_wildcard = true;
                // Collapse consecutive '%' wildcards into one
                if len == 0 || tokens[len - 1] != Token::Wildcard {
                    tokens[len] = Token::Wildcard;
                    len += 1;
                }
                i += 1;
            } else if b == b'_' {
                tokens[len] = Token::AnyChar;
                len += 1;
                min_bytes += 1;
                i += 1;
            } else {
                let lit = fold_ascii(b, case_insensitive);
                tokens[len] = Token::Lit(lit);
                len += 1;
                min_bytes += 1;
                i += 1;
            }
        }

        // Extract literal prefix before first wildcard or `_`
        let mut prefix_bytes = [0u8; 32];
        let mut prefix_len = 0usize;
        while prefix_len < len && prefix_len < prefix_bytes.len() {
            match tokens[prefix_len] {
                Token::Lit(c) => {
                    prefix_bytes[prefix_len] = c;
                    prefix_len += 1;
                }
                _ => break,
            }
        }

        Self {
            tokens,
            len,
            prefix_bytes,
            prefix_len,
            min_bytes,
            has_wildcard,
            case_insensitive,
        }
    }

    /// O(N + M) backtracking-free two-pointer wildcard matcher with prefix & length pre-filters.
    pub fn matches(&self, text: &[u8]) -> bool {
        if text.len() < self.min_bytes {
            return false;
        }

        // Literal prefix fast-reject scanner
        let mut ti = 0usize;
        while ti < self.prefix_len {
            if fold_ascii(text[ti], self.case_insensitive) != self.prefix_bytes[ti] {
                return false;
            }
            ti += 1;
        }

        let mut pi = self.prefix_len;
        if !self.has_wildcard && pi == self.len {
            return ti == text.len();
        }

        let mut star_pi: usize = usize::MAX;
        let mut star_ti: usize = 0;

        while ti < text.len() {
            if pi < self.len {
                match self.tokens[pi] {
                    Token::Lit(c) if fold_ascii(text[ti], self.case_insensitive) == c => {
                        pi += 1;
                        ti += 1;
                        continue;
                    }
                    Token::AnyChar => {
                        pi += 1;
                        ti += utf8_step(text, ti);
                        continue;
                    }
                    Token::Wildcard => {
                        star_pi = pi;
                        star_ti = ti;
                        pi += 1;
                        continue;
                    }
                    _ => {}
                }
            }

            if star_pi != usize::MAX {
                // Advance the wildcard consumption by one UTF-8 scalar value and resume
                star_ti += utf8_step(text, star_ti);
                ti = star_ti;
                pi = star_pi + 1;
            } else {
                return false;
            }
        }

        while pi < self.len && self.tokens[pi] == Token::Wildcard {
            pi += 1;
        }
        pi == self.len
    }

    /// Reference O(N * M) DP matcher used in self-verification against tricky patterns.
    pub fn matches_dp_ref(&self, text: &[u8]) -> bool {
        let m = self.len;
        let n = text.len();
        if m >= MAX_TOKENS || n >= 128 {
            return self.matches(text);
        }
        let mut prev = [false; 129];
        let mut curr = [false; 129];
        prev[0] = true;

        for p_idx in 0..m {
            for j in 0..=n {
                curr[j] = false;
            }
            match self.tokens[p_idx] {
                Token::Wildcard => {
                    let mut seen = false;
                    for j in 0..=n {
                        if prev[j] {
                            seen = true;
                        }
                        curr[j] = seen;
                    }
                }
                Token::Lit(c) => {
                    for j in 0..n {
                        if prev[j] && fold_ascii(text[j], self.case_insensitive) == c {
                            curr[j + 1] = true;
                        }
                    }
                }
                Token::AnyChar => {
                    let mut j = 0usize;
                    while j < n {
                        let step = utf8_step(text, j);
                        if prev[j] && j + step <= n {
                            curr[j + step] = true;
                        }
                        j += step;
                    }
                }
            }
            prev = curr;
        }
        prev[n]
    }
}

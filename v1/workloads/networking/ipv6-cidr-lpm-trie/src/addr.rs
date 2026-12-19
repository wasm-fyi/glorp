use bitflags::bitflags;
use smallvec::SmallVec;

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub struct Ipv6Addr(pub u128);

impl Ipv6Addr {
    pub const UNSPECIFIED: Self = Self(0);

    #[inline]
    pub const fn from_segments(segs: [u16; 8]) -> Self {
        let mut v: u128 = 0;
        let mut i = 0;
        while i < 8 {
            v = (v << 16) | (segs[i] as u128);
            i += 1;
        }
        Self(v)
    }

    #[inline]
    pub const fn nibble_at(self, idx: u8) -> u8 {
        debug_assert!(idx < 32);
        ((self.0 >> ((31 - idx) * 4)) & 0xF) as u8
    }

    #[inline]
    pub const fn mask_prefix(self, prefix_len: u8) -> Self {
        if prefix_len == 0 {
            Self(0)
        } else if prefix_len >= 128 {
            self
        } else {
            let mask = !0u128 << (128 - prefix_len as u32);
            Self(self.0 & mask)
        }
    }

    /// Parse RFC 4291 / RFC 5952 IPv6 text (supports `::` compression and embedded IPv4).
    pub fn parse(s: &str) -> Option<Self> {
        let bytes = s.as_bytes();
        if bytes.is_empty() {
            return None;
        }
        let mut double_colon_idx: Option<usize> = None;
        let mut i = 0usize;
        if bytes.len() >= 2 && bytes[0] == b':' && bytes[1] == b':' {
            double_colon_idx = Some(0);
            i = 2;
        }

        let mut head: [u16; 8] = [0; 8];
        let mut head_len = 0usize;
        let mut tail: [u16; 8] = [0; 8];
        let mut tail_len = 0usize;

        while i < bytes.len() {
            // Check for embedded IPv4 in the final segment (contains '.' and no ':')
            if find_byte(&bytes[i..], b':').is_none() && find_byte(&bytes[i..], b'.').is_some() {
                let ipv4 = parse_ipv4(&bytes[i..])?;
                let hi = (ipv4 >> 16) as u16;
                let lo = (ipv4 & 0xFFFF) as u16;
                if double_colon_idx.is_some() {
                    if tail_len + 2 > 8 {
                        return None;
                    }
                    tail[tail_len] = hi;
                    tail[tail_len + 1] = lo;
                    tail_len += 2;
                } else {
                    if head_len + 2 != 8 {
                        return None;
                    }
                    head[head_len] = hi;
                    head[head_len + 1] = lo;
                    head_len += 2;
                }
                break;
            }

            let mut val: u32 = 0;
            let mut digits = 0usize;
            while i < bytes.len() && bytes[i] != b':' {
                let d = hex_val(bytes[i])?;
                val = (val << 4) | (d as u32);
                digits += 1;
                if digits > 4 {
                    return None;
                }
                i += 1;
            }
            if digits == 0 {
                return None;
            }
            if double_colon_idx.is_some() {
                if tail_len >= 8 {
                    return None;
                }
                tail[tail_len] = val as u16;
                tail_len += 1;
            } else {
                if head_len >= 8 {
                    return None;
                }
                head[head_len] = val as u16;
                head_len += 1;
            }

            if i < bytes.len() {
                if bytes[i] != b':' {
                    return None;
                }
                i += 1;
                if i < bytes.len() && bytes[i] == b':' {
                    if double_colon_idx.is_some() {
                        return None;
                    }
                    double_colon_idx = Some(head_len);
                    i += 1;
                    if i == bytes.len() {
                        break;
                    }
                } else if i == bytes.len() {
                    return None;
                }
            }
        }

        let mut segs = [0u16; 8];
        if double_colon_idx.is_some() {
            let zeros = 8usize.checked_sub(head_len + tail_len)?;
            if zeros == 0 {
                return None;
            }
            segs[..head_len].copy_from_slice(&head[..head_len]);
            segs[head_len + zeros..].copy_from_slice(&tail[..tail_len]);
        } else {
            if head_len != 8 {
                return None;
            }
            segs = head;
        }
        Some(Self::from_segments(segs))
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Ipv6Cidr {
    pub network: Ipv6Addr,
    pub prefix_len: u8,
}

impl Ipv6Cidr {
    #[inline]
    pub const fn new(addr: Ipv6Addr, prefix_len: u8) -> Self {
        Self {
            network: addr.mask_prefix(prefix_len),
            prefix_len,
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        let slash = find_byte(s.as_bytes(), b'/')?;
        let addr = Ipv6Addr::parse(&s[..slash])?;
        let plen_bytes = &s.as_bytes()[slash + 1..];
        if plen_bytes.is_empty() || plen_bytes.len() > 3 {
            return None;
        }
        let mut plen: u16 = 0;
        for &b in plen_bytes {
            if !b.is_ascii_digit() {
                return None;
            }
            plen = plen * 10 + (b - b'0') as u16;
        }
        if plen > 128 {
            return None;
        }
        Some(Self::new(addr, plen as u8))
    }

    #[inline]
    pub const fn matches(self, addr: Ipv6Addr) -> bool {
        addr.mask_prefix(self.prefix_len).0 == self.network.0
    }
}

bitflags! {
    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub struct RouteFlags: u16 {
        const ACTIVE      = 1 << 0;
        const BEST        = 1 << 1;
        const ECMP        = 1 << 2;
        const CONNECTED   = 1 << 3;
        const RECURSIVE   = 1 << 4;
        const BLACKHOLE   = 1 << 5;
        const RPKI_VALID  = 1 << 6;
        const RPKI_INVAL  = 1 << 7;
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum BgpOrigin {
    Igp = 0,
    Egp = 1,
    Incomplete = 2,
}

#[derive(Clone, Debug)]
pub struct BgpRoute {
    pub cidr: Ipv6Cidr,
    pub next_hop: Ipv6Addr,
    pub origin_as: u32,
    pub next_hop_as: u32,
    pub local_pref: u32,
    pub med: u32,
    pub as_path: SmallVec<[u32; 6]>,
    pub origin: BgpOrigin,
    pub egress_if: u16,
    pub flags: RouteFlags,
}

impl BgpRoute {
    pub fn is_better_than(&self, other: &Self) -> bool {
        if self.local_pref != other.local_pref {
            return self.local_pref > other.local_pref;
        }
        if self.as_path.len() != other.as_path.len() {
            return self.as_path.len() < other.as_path.len();
        }
        if (self.origin as u8) != (other.origin as u8) {
            return (self.origin as u8) < (other.origin as u8);
        }
        if self.med != other.med {
            return self.med < other.med;
        }
        self.next_hop_as < other.next_hop_as
    }
}

#[inline]
fn find_byte(hay: &[u8], needle: u8) -> Option<usize> {
    let mut i = 0;
    while i < hay.len() {
        if hay[i] == needle {
            return Some(i);
        }
        i += 1;
    }
    None
}

#[inline]
fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn parse_ipv4(bytes: &[u8]) -> Option<u32> {
    let mut acc: u32 = 0;
    let mut octets = 0usize;
    let mut i = 0usize;
    while i < bytes.len() {
        let mut val: u32 = 0;
        let mut digits = 0usize;
        while i < bytes.len() && bytes[i] != b'.' {
            if !bytes[i].is_ascii_digit() {
                return None;
            }
            val = val * 10 + (bytes[i] - b'0') as u32;
            digits += 1;
            if digits > 3 || val > 255 {
                return None;
            }
            i += 1;
        }
        if digits == 0 {
            return None;
        }
        acc = (acc << 8) | val;
        octets += 1;
        if i < bytes.len() {
            if bytes[i] != b'.' || octets >= 4 {
                return None;
            }
            i += 1;
            if i == bytes.len() {
                return None;
            }
        }
    }
    if octets == 4 {
        Some(acc)
    } else {
        None
    }
}

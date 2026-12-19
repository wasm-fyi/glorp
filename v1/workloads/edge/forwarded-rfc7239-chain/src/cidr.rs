use core::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use core::str::FromStr;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cidr {
    V4 { net: u32, mask: u32 },
    V6 { net: u128, mask: u128 },
}

impl Cidr {
    pub fn parse(s: &str) -> Option<Self> {
        let (addr_s, prefix_s) = match s.split_once('/') {
            Some((a, p)) => (a, Some(p)),
            None => (s, None),
        };
        let ip = IpAddr::from_str(addr_s).ok()?;
        match ip {
            IpAddr::V4(v4) => {
                let prefix = match prefix_s {
                    Some(p) => p.parse::<u32>().ok()?,
                    None => 32,
                };
                if prefix > 32 {
                    return None;
                }
                let mask = if prefix == 0 { 0 } else { !0u32 << (32 - prefix) };
                let net = u32::from_be_bytes(v4.octets()) & mask;
                Some(Cidr::V4 { net, mask })
            }
            IpAddr::V6(v6) => {
                let prefix = match prefix_s {
                    Some(p) => p.parse::<u32>().ok()?,
                    None => 128,
                };
                if prefix > 128 {
                    return None;
                }
                let mask = if prefix == 0 { 0 } else { !0u128 << (128 - prefix) };
                let net = u128::from_be_bytes(v6.octets()) & mask;
                Some(Cidr::V6 { net, mask })
            }
        }
    }

    pub fn contains(&self, ip: IpAddr) -> bool {
        let canonical = normalize_ip(ip);
        match (self, canonical) {
            (Cidr::V4 { net, mask }, IpAddr::V4(v4)) => {
                (u32::from_be_bytes(v4.octets()) & *mask) == *net
            }
            (Cidr::V6 { net, mask }, IpAddr::V6(v6)) => {
                (u128::from_be_bytes(v6.octets()) & *mask) == *net
            }
            _ => false,
        }
    }
}

#[inline]
pub fn normalize_ip(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                IpAddr::V4(v4)
            } else {
                IpAddr::V6(v6)
            }
        }
        v4 => v4,
    }
}

/// Parse an RFC 7239 node identifier such as:
/// - `192.0.2.43`
/// - `192.0.2.43:47011`
/// - `[2001:db8:cafe::17]`
/// - `[2001:db8:cafe::17]:4711`
/// - `2001:db8:cafe::17` (unbracketed IPv6 in XFF)
/// Returns `Some((IpAddr, Option<u16>))`, or `None` for obfuscated (`_hidden`) / `unknown`.
pub fn parse_node_ip(raw: &str) -> Option<(IpAddr, Option<u16>)> {
    let s = raw.trim();
    if s.is_empty() || s.starts_with('_') || s.eq_ignore_ascii_case("unknown") {
        return None;
    }
    if let Some(rest) = s.strip_prefix('[') {
        let close = rest.find(']')?;
        let ip_str = &rest[..close];
        let v6 = Ipv6Addr::from_str(ip_str).ok()?;
        let after = &rest[close + 1..];
        let port = if let Some(port_s) = after.strip_prefix(':') {
            port_s.parse::<u16>().ok()
        } else if after.is_empty() {
            None
        } else {
            return None;
        };
        return Some((normalize_ip(IpAddr::V6(v6)), port));
    }

    // Try plain IPv4 or IPv6 first
    if let Ok(ip) = IpAddr::from_str(s) {
        return Some((normalize_ip(ip), None));
    }

    // Try IPv4:port (single colon)
    if let Some((host, port_s)) = s.rsplit_once(':') {
        if !host.contains(':') {
            if let (Ok(v4), Ok(port)) = (Ipv4Addr::from_str(host), port_s.parse::<u16>()) {
                return Some((IpAddr::V4(v4), Some(port)));
            }
        }
    }
    None
}

use alloc::string::String;
use core::net::IpAddr;
use nom::{
    branch::alt,
    bytes::complete::{escaped_transform, is_not, tag, take_while1},
    character::complete::{char, multispace0},
    combinator::{map, opt, value},
    multi::separated_list1,
    sequence::{delimited, preceded, separated_pair, terminated},
    IResult,
};
use smallvec::SmallVec;

use crate::cidr::{normalize_ip, parse_node_ip, Cidr};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ProtoKind {
    Http,
    Https,
    Other,
}

#[derive(Clone, Debug)]
pub struct ForwardedHop {
    pub client_for: Option<(IpAddr, Option<u16>)>,
    pub raw_for: Option<String>,
    pub by: Option<(IpAddr, Option<u16>)>,
    pub host: Option<String>,
    pub proto: Option<ProtoKind>,
}

impl ForwardedHop {
    fn empty() -> Self {
        Self {
            client_for: None,
            raw_for: None,
            by: None,
            host: None,
            proto: None,
        }
    }
}

fn is_token_char(c: char) -> bool {
    c.is_ascii_alphanumeric()
        || matches!(
            c,
            '!' | '#' | '$' | '%' | '&' | '\'' | '*' | '+' | '-' | '.' | '^' | '_' | '`' | '|' | '~'
        )
}

fn is_unquoted_val_char(c: char) -> bool {
    !matches!(c, ';' | ',' | '"' | ' ' | '\t')
}

fn parse_quoted_string(input: &str) -> IResult<&str, String> {
    delimited(
        char('"'),
        alt((
            escaped_transform(
                is_not("\\\""),
                '\\',
                alt((
                    value("\"", tag("\"")),
                    value("\\", tag("\\")),
                    map(take_while1(|c: char| c.is_ascii()), |s: &str| &s[..1]),
                )),
            ),
            map(tag(""), |_| String::new()),
        )),
        char('"'),
    )(input)
}

fn parse_param_value(input: &str) -> IResult<&str, String> {
    preceded(
        multispace0,
        alt((
            parse_quoted_string,
            map(take_while1(is_unquoted_val_char), String::from),
        )),
    )(input)
}

fn parse_param(input: &str) -> IResult<&str, (&str, String)> {
    separated_pair(
        preceded(multispace0, take_while1(is_token_char)),
        delimited(multispace0, char('='), multispace0),
        terminated(parse_param_value, multispace0),
    )(input)
}

fn parse_forwarded_element(input: &str) -> IResult<&str, ForwardedHop> {
    let (rest, params) = separated_list1(delimited(multispace0, char(';'), multispace0), parse_param)(input)?;
    let mut hop = ForwardedHop::empty();
    for (k, v) in params {
        if k.eq_ignore_ascii_case("for") {
            hop.client_for = parse_node_ip(&v);
            hop.raw_for = Some(v);
        } else if k.eq_ignore_ascii_case("by") {
            hop.by = parse_node_ip(&v);
        } else if k.eq_ignore_ascii_case("host") {
            hop.host = Some(v);
        } else if k.eq_ignore_ascii_case("proto") {
            hop.proto = if v.eq_ignore_ascii_case("https") {
                Some(ProtoKind::Https)
            } else if v.eq_ignore_ascii_case("http") {
                Some(ProtoKind::Http)
            } else {
                Some(ProtoKind::Other)
            };
        }
    }
    Ok((rest, hop))
}

pub fn parse_rfc7239_forwarded(header: &str) -> Option<SmallVec<[ForwardedHop; 16]>> {
    let trimmed = header.trim();
    if trimmed.is_empty() {
        return Some(SmallVec::new());
    }
    let res: IResult<&str, _> = separated_list1(
        delimited(multispace0, char(','), multispace0),
        parse_forwarded_element,
    )(trimmed);
    match res {
        Ok((rest, vec)) if rest.trim().is_empty() => {
            let mut sv = SmallVec::new();
            for h in vec {
                sv.push(h);
            }
            Some(sv)
        }
        _ => None,
    }
}

pub fn parse_x_forwarded_for(header: &str) -> SmallVec<[ForwardedHop; 16]> {
    let mut sv = SmallVec::new();
    for part in header.split(',') {
        let p = part.trim();
        if p.is_empty() {
            continue;
        }
        let mut hop = ForwardedHop::empty();
        hop.client_for = parse_node_ip(p);
        hop.raw_for = Some(String::from(p));
        sv.push(hop);
    }
    sv
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ResolvedClient {
    pub client_ip: IpAddr,
    pub client_port: Option<u16>,
    pub stripped_hops: u8,
    pub proto: Option<ProtoKind>,
    pub host_hash: u32,
}

fn is_trusted(ip: IpAddr, trusted: &[Cidr]) -> bool {
    trusted.iter().any(|c| c.contains(ip))
}

fn fnv32(s: &str) -> u32 {
    let mut h = 2166136261u32;
    for &b in s.as_bytes() {
        h ^= b as u32;
        h = h.wrapping_mul(16777619);
    }
    h
}

/// Strip trusted proxy hops right-to-left starting from `peer_ip`.
/// If `peer_ip` itself is untrusted, return `peer_ip` immediately without trusting header hops.
pub fn resolve_client_ip(
    peer_ip: IpAddr,
    hops: &[ForwardedHop],
    trusted: &[Cidr],
) -> ResolvedClient {
    let norm_peer = normalize_ip(peer_ip);
    if !is_trusted(norm_peer, trusted) || hops.is_empty() {
        return ResolvedClient {
            client_ip: norm_peer,
            client_port: None,
            stripped_hops: 0,
            proto: None,
            host_hash: 0,
        };
    }

    let mut stripped: u8 = 1; // peer_ip was a trusted proxy
    let mut last_trusted_proto: Option<ProtoKind> = None;
    let mut last_host_hash: u32 = 0;

    // Walk right-to-left through parsed hops
    for hop in hops.iter().rev() {
        if let Some(ref p) = hop.proto {
            last_trusted_proto = Some(p.clone());
        }
        if let Some(ref host) = hop.host {
            last_host_hash = fnv32(host);
        }
        match hop.client_for {
            Some((ip, port)) => {
                if is_trusted(ip, trusted) {
                    stripped = stripped.saturating_add(1);
                    continue;
                }
                return ResolvedClient {
                    client_ip: ip,
                    client_port: port,
                    stripped_hops: stripped,
                    proto: last_trusted_proto,
                    host_hash: last_host_hash,
                };
            }
            None => {
                // Obfuscated/unparseable hop (e.g., _gazonk) terminates trusted chain
                break;
            }
        }
    }

    // All hops were trusted (or hit obfuscated hop): fall back to peer_ip
    let _ = opt::<_, _, nom::error::Error<&str>, _>(tag(""));
    ResolvedClient {
        client_ip: norm_peer,
        client_port: None,
        stripped_hops: stripped,
        proto: last_trusted_proto,
        host_hash: last_host_hash,
    }
}

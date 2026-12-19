use nom::{
    bytes::complete::{tag, take_till1, take_while1},
    character::complete::{char, digit1, space1},
    combinator::{map_res, opt},
    multi::separated_list1,
    sequence::{preceded, tuple},
    IResult,
};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "sdp_exn")]
extern "C" {
    fn sdp_exn_reset();
    fn sdp_exn_guard(kind: i32, line: i32, code: i32) -> i32;
    fn sdp_exn_fault_digest() -> i32;
}

#[derive(Debug, Clone)]
pub struct Origin<'a> {
    pub username: &'a str,
    pub sess_id: u64,
    pub sess_version: u64,
    pub nettype: &'a str,
    pub addrtype: &'a str,
    pub unicast_addr: &'a str,
}

#[derive(Debug, Clone)]
pub struct IceCandidate<'a> {
    pub foundation: &'a str,
    pub component: u8,
    pub transport: &'a str,
    pub priority: u32,
    pub address: &'a str,
    pub port: u16,
    pub cand_type: &'a str,
}

#[derive(Debug, Clone)]
pub struct DtlsFingerprint<'a> {
    pub alg: &'a str,
    pub digest_hex: &'a str,
}

#[derive(Debug, Clone)]
pub struct RtpMap<'a> {
    pub payload_type: u8,
    pub encoding: &'a str,
    pub clock_rate: u32,
    pub params: Option<&'a str>,
}

#[derive(Debug, Clone)]
pub struct ExtMap<'a> {
    pub id: u16,
    pub direction: Option<&'a str>,
    pub uri: &'a str,
}

#[derive(Debug, Clone)]
pub struct MediaSection<'a> {
    pub media_type: &'a str,
    pub port: u16,
    pub proto: &'a str,
    pub formats: Vec<&'a str>,
    pub mid: Option<&'a str>,
    pub ice_ufrag: Option<&'a str>,
    pub ice_pwd: Option<&'a str>,
    pub setup: Option<&'a str>,
    pub direction: &'a str,
    pub fingerprint: Option<DtlsFingerprint<'a>>,
    pub candidates: Vec<IceCandidate<'a>>,
    pub rtpmaps: Vec<RtpMap<'a>>,
    pub extmaps: Vec<ExtMap<'a>>,
    pub fmtps: Vec<(u8, &'a str)>,
}

#[derive(Debug, Clone)]
pub struct SdpSession<'a> {
    pub version: u8,
    pub origin: Option<Origin<'a>>,
    pub session_name: &'a str,
    pub bundle_mids: Vec<&'a str>,
    pub session_fingerprint: Option<DtlsFingerprint<'a>>,
    pub media: Vec<MediaSection<'a>>,
}

fn non_ws(input: &str) -> IResult<&str, &str> {
    take_while1(|c: char| c != ' ' && c != '\t' && c != '\r' && c != '\n')(input)
}

fn parse_u8(input: &str) -> IResult<&str, u8> {
    map_res(digit1, str::parse::<u8>)(input)
}

fn parse_u16(input: &str) -> IResult<&str, u16> {
    map_res(digit1, str::parse::<u16>)(input)
}

fn parse_u32(input: &str) -> IResult<&str, u32> {
    map_res(digit1, str::parse::<u32>)(input)
}

fn parse_u64(input: &str) -> IResult<&str, u64> {
    map_res(digit1, str::parse::<u64>)(input)
}

fn parse_origin(input: &str) -> IResult<&str, Origin<'_>> {
    let (rest, (username, _, sess_id, _, sess_version, _, nettype, _, addrtype, _, unicast_addr)) =
        tuple((
            non_ws,
            space1,
            parse_u64,
            space1,
            parse_u64,
            space1,
            non_ws,
            space1,
            non_ws,
            space1,
            non_ws,
        ))(input)?;
    Ok((
        rest,
        Origin {
            username,
            sess_id,
            sess_version,
            nettype,
            addrtype,
            unicast_addr,
        },
    ))
}

fn parse_media_line(input: &str) -> IResult<&str, (&str, u16, &str, Vec<&str>)> {
    let (rest, (media_type, _, port, _, proto, _, fmts)) = tuple((
        non_ws,
        space1,
        parse_u16,
        space1,
        non_ws,
        space1,
        separated_list1(space1, non_ws),
    ))(input)?;
    Ok((rest, (media_type, port, proto, fmts)))
}

fn parse_candidate(input: &str) -> IResult<&str, IceCandidate<'_>> {
    let (
        rest,
        (foundation, _, component, _, transport, _, priority, _, address, _, port, _, _, _, cand_type),
    ) = tuple((
        non_ws,
        space1,
        parse_u8,
        space1,
        non_ws,
        space1,
        parse_u32,
        space1,
        non_ws,
        space1,
        parse_u16,
        space1,
        tag("typ"),
        space1,
        non_ws,
    ))(input)?;
    Ok((
        rest,
        IceCandidate {
            foundation,
            component,
            transport,
            priority,
            address,
            port,
            cand_type,
        },
    ))
}

fn parse_fingerprint(input: &str) -> IResult<&str, DtlsFingerprint<'_>> {
    let (rest, (alg, _, digest_hex)) = tuple((non_ws, space1, non_ws))(input)?;
    Ok((rest, DtlsFingerprint { alg, digest_hex }))
}

fn parse_rtpmap(input: &str) -> IResult<&str, RtpMap<'_>> {
    let (rest, (pt, _, encoding, _, clock_rate, params)) = tuple((
        parse_u8,
        space1,
        take_till1(|c: char| c == '/'),
        char('/'),
        parse_u32,
        opt(preceded(char('/'), non_ws)),
    ))(input)?;
    Ok((
        rest,
        RtpMap {
            payload_type: pt,
            encoding,
            clock_rate,
            params,
        },
    ))
}

fn parse_extmap(input: &str) -> IResult<&str, ExtMap<'_>> {
    let (rest, (id, direction, _, uri)) = tuple((
        parse_u16,
        opt(preceded(char('/'), take_till1(|c: char| c == ' '))),
        space1,
        non_ws,
    ))(input)?;
    Ok((rest, ExtMap { id, direction, uri }))
}

fn parse_fmtp(input: &str) -> IResult<&str, (u8, &str)> {
    let (rest, (pt, _, params)) = tuple((parse_u8, space1, take_while1(|c| c != '\r' && c != '\n')))(input)?;
    Ok((rest, (pt, params)))
}

fn parse_sdp_document(doc: &str) -> Result<SdpSession<'_>, i32> {
    let mut session = SdpSession {
        version: 255,
        origin: None,
        session_name: "",
        bundle_mids: Vec::new(),
        session_fingerprint: None,
        media: Vec::new(),
    };

    let mut cur_media: Option<MediaSection<'_>> = None;

    for (idx, raw_line) in doc.lines().enumerate() {
        let line_no = (idx + 1) as i32;
        let line = raw_line.trim_end_matches('\r');
        if line.is_empty() {
            continue;
        }
        let bytes = line.as_bytes();
        if bytes.len() < 2 || bytes[1] != b'=' {
            return Err(unsafe { sdp_exn_guard(4, line_no, 1) });
        }
        let key = bytes[0];
        let val = &line[2..];

        match key {
            b'v' => {
                if val != "0" {
                    return Err(unsafe { sdp_exn_guard(1, line_no, 10) });
                }
                session.version = 0;
            }
            b'o' => {
                let Ok((_, orig)) = parse_origin(val) else {
                    return Err(unsafe { sdp_exn_guard(2, line_no, 20) });
                };
                session.origin = Some(orig);
            }
            b's' => {
                session.session_name = val;
            }
            b'm' => {
                if let Some(m) = cur_media.take() {
                    session.media.push(m);
                }
                let Ok((_, (media_type, port, proto, formats))) = parse_media_line(val) else {
                    return Err(unsafe { sdp_exn_guard(3, line_no, 30) });
                };
                cur_media = Some(MediaSection {
                    media_type,
                    port,
                    proto,
                    formats,
                    mid: None,
                    ice_ufrag: None,
                    ice_pwd: None,
                    setup: None,
                    direction: "sendrecv",
                    fingerprint: None,
                    candidates: Vec::new(),
                    rtpmaps: Vec::new(),
                    extmaps: Vec::new(),
                    fmtps: Vec::new(),
                });
            }
            b'a' => {
                if let Some((attr_name, attr_val)) = val.split_once(':') {
                    match attr_name {
                        "group" => {
                            if let Some(rest) = attr_val.strip_prefix("BUNDLE ") {
                                for mid in rest.split_whitespace() {
                                    session.bundle_mids.push(mid);
                                }
                            }
                        }
                        "fingerprint" => {
                            let Ok((_, fp)) = parse_fingerprint(attr_val) else {
                                return Err(unsafe { sdp_exn_guard(4, line_no, 41) });
                            };
                            if let Some(m) = cur_media.as_mut() {
                                m.fingerprint = Some(fp);
                            } else {
                                session.session_fingerprint = Some(fp);
                            }
                        }
                        "candidate" => {
                            let Ok((_, cand)) = parse_candidate(attr_val) else {
                                return Err(unsafe { sdp_exn_guard(4, line_no, 42) });
                            };
                            if let Some(m) = cur_media.as_mut() {
                                m.candidates.push(cand);
                            }
                        }
                        "rtpmap" => {
                            let Ok((_, rm)) = parse_rtpmap(attr_val) else {
                                return Err(unsafe { sdp_exn_guard(4, line_no, 43) });
                            };
                            if let Some(m) = cur_media.as_mut() {
                                m.rtpmaps.push(rm);
                            }
                        }
                        "extmap" => {
                            let Ok((_, em)) = parse_extmap(attr_val) else {
                                return Err(unsafe { sdp_exn_guard(4, line_no, 44) });
                            };
                            if let Some(m) = cur_media.as_mut() {
                                m.extmaps.push(em);
                            }
                        }
                        "fmtp" => {
                            let Ok((_, fm)) = parse_fmtp(attr_val) else {
                                return Err(unsafe { sdp_exn_guard(4, line_no, 45) });
                            };
                            if let Some(m) = cur_media.as_mut() {
                                m.fmtps.push(fm);
                            }
                        }
                        "mid" => {
                            if let Some(m) = cur_media.as_mut() {
                                m.mid = Some(attr_val);
                            }
                        }
                        "ice-ufrag" => {
                            if let Some(m) = cur_media.as_mut() {
                                m.ice_ufrag = Some(attr_val);
                            }
                        }
                        "ice-pwd" => {
                            if let Some(m) = cur_media.as_mut() {
                                m.ice_pwd = Some(attr_val);
                            }
                        }
                        "setup" => {
                            if let Some(m) = cur_media.as_mut() {
                                m.setup = Some(attr_val);
                            }
                        }
                        _ => {}
                    }
                } else if let Some(m) = cur_media.as_mut() {
                    if matches!(val, "sendrecv" | "sendonly" | "recvonly" | "inactive") {
                        m.direction = val;
                    }
                }
            }
            _ => {}
        }
    }

    if let Some(m) = cur_media.take() {
        session.media.push(m);
    }

    if session.version != 0 {
        return Err(unsafe { sdp_exn_guard(1, 1, 99) });
    }
    Ok(session)
}

fn hash_session(s: &SdpSession<'_>, mut acc: u64) -> u64 {
    let mut mix = |bytes: &[u8]| {
        acc = xxh64(bytes, acc);
    };
    mix(s.session_name.as_bytes());
    if let Some(o) = &s.origin {
        mix(o.username.as_bytes());
        mix(&o.sess_id.to_le_bytes());
        mix(&o.sess_version.to_le_bytes());
        mix(o.unicast_addr.as_bytes());
    }
    for mid in &s.bundle_mids {
        mix(mid.as_bytes());
    }
    if let Some(fp) = &s.session_fingerprint {
        mix(fp.alg.as_bytes());
        mix(fp.digest_hex.as_bytes());
    }
    for m in &s.media {
        mix(m.media_type.as_bytes());
        mix(&m.port.to_le_bytes());
        mix(m.proto.as_bytes());
        mix(m.direction.as_bytes());
        if let Some(mid) = m.mid {
            mix(mid.as_bytes());
        }
        if let Some(u) = m.ice_ufrag {
            mix(u.as_bytes());
        }
        if let Some(p) = m.ice_pwd {
            mix(p.as_bytes());
        }
        if let Some(st) = m.setup {
            mix(st.as_bytes());
        }
        if let Some(fp) = &m.fingerprint {
            mix(fp.alg.as_bytes());
            mix(fp.digest_hex.as_bytes());
        }
        for c in &m.candidates {
            mix(c.foundation.as_bytes());
            mix(&[c.component]);
            mix(c.transport.as_bytes());
            mix(&c.priority.to_le_bytes());
            mix(c.address.as_bytes());
            mix(&c.port.to_le_bytes());
            mix(c.cand_type.as_bytes());
        }
        for rm in &m.rtpmaps {
            mix(&[rm.payload_type]);
            mix(rm.encoding.as_bytes());
            mix(&rm.clock_rate.to_le_bytes());
            if let Some(pr) = rm.params {
                mix(pr.as_bytes());
            }
        }
        for em in &m.extmaps {
            mix(&em.id.to_le_bytes());
            if let Some(d) = em.direction {
                mix(d.as_bytes());
            }
            mix(em.uri.as_bytes());
        }
        for (pt, params) in &m.fmtps {
            mix(&[*pt]);
            mix(params.as_bytes());
        }
    }
    acc
}

const WEBRTC_OFFER: &str = "\
v=0\r\n\
o=- 4611731400430051336 2 IN IP4 127.0.0.1\r\n\
s=webrtc-call-v3\r\n\
t=0 0\r\n\
a=group:BUNDLE 0 1 2\r\n\
a=fingerprint:sha-256 9C:2D:71:A4:B8:0E:55:F1:12:4C:33:89:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD\r\n\
m=audio 9 UDP/TLS/RTP/SAVPF 111 9 0 8\r\n\
c=IN IP4 0.0.0.0\r\n\
a=mid:0\r\n\
a=sendrecv\r\n\
a=ice-ufrag:u8Kx\r\n\
a=ice-pwd:p9QwErTyUiOpAsDfGhJkLzXc\r\n\
a=setup:actpass\r\n\
a=extmap:1 urn:ietf:params:rtp-hdrext:ssrc-audio-level\r\n\
a=extmap:2/sendonly http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time\r\n\
a=rtpmap:111 opus/48000/2\r\n\
a=fmtp:111 minptime=10;useinbandfec=1\r\n\
a=rtpmap:9 G722/8000\r\n\
a=candidate:842163049 1 udp 1677729535 203.0.113.45 54321 typ srflx raddr 192.168.1.10 rport 54321 generation 0\r\n\
a=candidate:192837465 2 tcp 1518280447 192.168.1.10 9 typ host tcptype active generation 0\r\n\
m=video 9 UDP/TLS/RTP/SAVPF 96 97 98\r\n\
c=IN IP4 0.0.0.0\r\n\
a=mid:1\r\n\
a=sendonly\r\n\
a=ice-ufrag:v2Lm\r\n\
a=ice-pwd:zXcVbNmAsDfGhJkLqWeRtYuI\r\n\
a=setup:actpass\r\n\
a=extmap:3 urn:ietf:params:rtp-hdrext:sdes:mid\r\n\
a=extmap:4 urn:3gpp:video-orientation\r\n\
a=rtpmap:96 VP8/90000\r\n\
a=rtpmap:97 VP9/90000\r\n\
a=fmtp:97 profile-id=2\r\n\
a=rtpmap:98 AV1/90000\r\n\
a=candidate:314159265 1 udp 2122260223 198.51.100.77 49152 typ host generation 0\r\n\
m=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n\
a=mid:2\r\n\
a=setup:actpass\r\n\
a=sctp-port:5000\r\n";

const BAD_SDP_VER: &str = "v=1\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=-\r\n";
const BAD_SDP_ORIG: &str = "v=0\r\no=alice not_a_num 1 IN IP4 10.0.0.1\r\ns=-\r\n";
const BAD_SDP_MEDIA: &str = "v=0\r\no=- 1 1 IN IP4 10.0.0.1\r\ns=-\r\nm=video notaport RTP/AVP 96\r\n";
const BAD_SDP_ATTR: &str = "v=0\r\no=- 1 1 IN IP4 10.0.0.1\r\ns=-\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:999 badformat\r\n";

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { sdp_exn_reset() };
    let mut acc: u64 = 0x9E37_79B9_7F4A_7C15;

    for _round in 0..24 {
        let Ok(sess) = parse_sdp_document(WEBRTC_OFFER) else {
            return 0xDEAD_0001;
        };
        acc = hash_session(&sess, acc);

        let e1 = parse_sdp_document(BAD_SDP_VER).err().unwrap_or(0);
        let e2 = parse_sdp_document(BAD_SDP_ORIG).err().unwrap_or(0);
        let e3 = parse_sdp_document(BAD_SDP_MEDIA).err().unwrap_or(0);
        let e4 = parse_sdp_document(BAD_SDP_ATTR).err().unwrap_or(0);
        if (e1, e2, e3, e4) != (-1, -2, -3, -4) {
            return 0xDEAD_0002;
        }
        acc = xxh64(&[e1 as u8, e2 as u8, e3 as u8, e4 as u8], acc);
    }

    let fault_digest = unsafe { sdp_exn_fault_digest() } as u32 as u64;
    acc ^ (fault_digest.wrapping_mul(0xBF58_476D_1CE4_E5B9))
}

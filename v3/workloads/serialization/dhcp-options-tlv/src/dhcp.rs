use byteorder::{BigEndian, ByteOrder};

#[link(wasm_import_module = "dhcp_exn")]
extern "C" {
    pub fn dhcp_exn_reset();
    pub fn dhcp_exn_fault_digest() -> i32;
    pub fn dhcp_scan_options_guard(ptr: *const u8, len: usize, out_overload: *mut i32) -> i32;
    pub fn dhcp_raise_bad_cookie(cookie: i32) -> i32;
}

pub const DHCP_COOKIE: [u8; 4] = [99, 130, 83, 99];
pub const BOOTP_HDR_LEN: usize = 236;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Option82Sub {
    pub sub_code: u8,
    pub data: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClasslessRoute {
    pub prefix_len: u8,
    pub net: [u8; 4],
    pub router: [u8; 4],
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DhcpOption {
    SubnetMask([u8; 4]),                  // 1
    Routers(Vec<[u8; 4]>),                // 3
    DnsServers(Vec<[u8; 4]>),             // 6
    HostName(String),                     // 12
    RequestedIp([u8; 4]),                 // 50
    LeaseTime(u32),                       // 51
    Overload(u8),                         // 52
    MsgType(u8),                          // 53
    ServerId([u8; 4]),                    // 54
    ParamReqList(Vec<u8>),                // 55
    MaxMsgSize(u16),                      // 57
    ClientId(Vec<u8>),                    // 61
    RelayAgentInfo(Vec<Option82Sub>),     // 82
    ClasslessRoutes(Vec<ClasslessRoute>), // 121
    VendorRaw(u8, Vec<u8>),               // generic/custom option (supports >255 via RFC 3396)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DhcpPacket {
    pub op: u8,
    pub htype: u8,
    pub hlen: u8,
    pub hops: u8,
    pub xid: u32,
    pub secs: u16,
    pub flags: u16,
    pub ciaddr: [u8; 4],
    pub yiaddr: [u8; 4],
    pub siaddr: [u8; 4],
    pub giaddr: [u8; 4],
    pub chaddr: [u8; 16],
    pub sname: [u8; 64],
    pub file: [u8; 128],
    pub options: Vec<DhcpOption>,
    pub file_options: Vec<DhcpOption>,
    pub sname_options: Vec<DhcpOption>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DhcpError {
    BadCookie,
    Truncated,
    BadLength,
    BadOverload,
    BadSubOption,
}

fn encode_option_payload(opt: &DhcpOption) -> (u8, Vec<u8>) {
    match opt {
        DhcpOption::SubnetMask(ip) => (1, ip.to_vec()),
        DhcpOption::Routers(ips) => {
            let mut b = Vec::with_capacity(ips.len() * 4);
            for ip in ips {
                b.extend_from_slice(ip);
            }
            (3, b)
        }
        DhcpOption::DnsServers(ips) => {
            let mut b = Vec::with_capacity(ips.len() * 4);
            for ip in ips {
                b.extend_from_slice(ip);
            }
            (6, b)
        }
        DhcpOption::HostName(s) => (12, s.as_bytes().to_vec()),
        DhcpOption::RequestedIp(ip) => (50, ip.to_vec()),
        DhcpOption::LeaseTime(sec) => {
            let mut b = [0u8; 4];
            BigEndian::write_u32(&mut b, *sec);
            (51, b.to_vec())
        }
        DhcpOption::Overload(v) => (52, vec![*v]),
        DhcpOption::MsgType(v) => (53, vec![*v]),
        DhcpOption::ServerId(ip) => (54, ip.to_vec()),
        DhcpOption::ParamReqList(list) => (55, list.clone()),
        DhcpOption::MaxMsgSize(sz) => {
            let mut b = [0u8; 2];
            BigEndian::write_u16(&mut b, *sz);
            (57, b.to_vec())
        }
        DhcpOption::ClientId(id) => (61, id.clone()),
        DhcpOption::RelayAgentInfo(subs) => {
            let mut b = Vec::new();
            for s in subs {
                b.push(s.sub_code);
                b.push(s.data.len() as u8);
                b.extend_from_slice(&s.data);
            }
            (82, b)
        }
        DhcpOption::ClasslessRoutes(routes) => {
            let mut b = Vec::new();
            for r in routes {
                b.push(r.prefix_len);
                let noct = (r.prefix_len as usize).div_ceil(8);
                b.extend_from_slice(&r.net[..noct]);
                b.extend_from_slice(&r.router);
            }
            (121, b)
        }
        DhcpOption::VendorRaw(code, data) => (*code, data.clone()),
    }
}

fn write_tlv_stream(opts: &[DhcpOption], out: &mut Vec<u8>, pad_to_min: usize) {
    for (idx, opt) in opts.iter().enumerate() {
        let (code, payload) = encode_option_payload(opt);
        if payload.len() <= 255 {
            out.push(code);
            out.push(payload.len() as u8);
            out.extend_from_slice(&payload);
        } else {
            // RFC 3396 split long option across multiple 255-byte chunks
            for chunk in payload.chunks(255) {
                out.push(code);
                out.push(chunk.len() as u8);
                out.extend_from_slice(chunk);
            }
        }
        if (idx & 1) == 1 {
            out.push(0); // Deterministic PAD(0) alignment byte to exercise branch-hinted PAD scanner
        }
    }
    out.push(255); // END
    while out.len() < pad_to_min {
        out.push(0);
    }
}

pub fn encode_dhcp_packet(pkt: &DhcpPacket) -> Result<Vec<u8>, DhcpError> {
    let mut buf = vec![0u8; BOOTP_HDR_LEN];
    buf[0] = pkt.op;
    buf[1] = pkt.htype;
    buf[2] = pkt.hlen;
    buf[3] = pkt.hops;
    BigEndian::write_u32(&mut buf[4..8], pkt.xid);
    BigEndian::write_u16(&mut buf[8..10], pkt.secs);
    BigEndian::write_u16(&mut buf[10..12], pkt.flags);
    buf[12..16].copy_from_slice(&pkt.ciaddr);
    buf[16..20].copy_from_slice(&pkt.yiaddr);
    buf[20..24].copy_from_slice(&pkt.siaddr);
    buf[24..28].copy_from_slice(&pkt.giaddr);
    buf[28..44].copy_from_slice(&pkt.chaddr);
    buf[44..108].copy_from_slice(&pkt.sname);
    buf[108..236].copy_from_slice(&pkt.file);

    let overload_mask = (!pkt.file_options.is_empty() as u8)
        | ((!pkt.sname_options.is_empty() as u8) << 1);

    if !pkt.file_options.is_empty() {
        let mut f_opts = Vec::with_capacity(128);
        write_tlv_stream(&pkt.file_options, &mut f_opts, 128);
        if f_opts.len() > 128 {
            return Err(DhcpError::BadLength);
        }
        buf[108..236].copy_from_slice(&f_opts[..128]);
    }
    if !pkt.sname_options.is_empty() {
        let mut s_opts = Vec::with_capacity(64);
        write_tlv_stream(&pkt.sname_options, &mut s_opts, 64);
        if s_opts.len() > 64 {
            return Err(DhcpError::BadLength);
        }
        buf[44..108].copy_from_slice(&s_opts[..64]);
    }

    buf.extend_from_slice(&DHCP_COOKIE);
    let mut main_opts = pkt.options.clone();
    if overload_mask != 0 && !main_opts.iter().any(|o| matches!(o, DhcpOption::Overload(_))) {
        main_opts.insert(0, DhcpOption::Overload(overload_mask));
    }
    write_tlv_stream(&main_opts, &mut buf, 300);
    Ok(buf)
}

fn parse_option_82(data: &[u8]) -> Result<Vec<Option82Sub>, DhcpError> {
    let mut pos = 0usize;
    let mut subs = Vec::new();
    while pos < data.len() {
        let sub_code = data[pos];
        if pos + 1 >= data.len() {
            return Err(DhcpError::BadSubOption);
        }
        let slen = data[pos + 1] as usize;
        if pos + 2 + slen > data.len() {
            return Err(DhcpError::BadSubOption);
        }
        subs.push(Option82Sub {
            sub_code,
            data: data[pos + 2..pos + 2 + slen].to_vec(),
        });
        pos += 2 + slen;
    }
    Ok(subs)
}

fn parse_option_121(data: &[u8]) -> Result<Vec<ClasslessRoute>, DhcpError> {
    let mut pos = 0usize;
    let mut routes = Vec::new();
    while pos < data.len() {
        let plen = data[pos];
        pos += 1;
        if plen > 32 {
            return Err(DhcpError::BadLength);
        }
        let noct = (plen as usize).div_ceil(8);
        if pos + noct + 4 > data.len() {
            return Err(DhcpError::Truncated);
        }
        let mut net = [0u8; 4];
        net[..noct].copy_from_slice(&data[pos..pos + noct]);
        pos += noct;
        let mut router = [0u8; 4];
        router.copy_from_slice(&data[pos..pos + 4]);
        pos += 4;
        routes.push(ClasslessRoute {
            prefix_len: plen,
            net,
            router,
        });
    }
    Ok(routes)
}

fn decode_tlv_area(area: &[u8]) -> Result<(Vec<DhcpOption>, u8), DhcpError> {
    let mut overload = 0i32;
    let rc = unsafe { dhcp_scan_options_guard(area.as_ptr(), area.len(), &mut overload) };
    if rc < 0 {
        return Err(match rc {
            -1 => DhcpError::Truncated,
            -2 => DhcpError::BadLength,
            _ => DhcpError::BadOverload,
        });
    }

    // Collect raw TLVs, coalescing RFC 3396 split options by code if consecutive/repeated
    let mut raw_tlvs: Vec<(u8, Vec<u8>)> = Vec::new();
    let mut pos = 0usize;
    while pos < area.len() {
        let code = area[pos];
        if code == 0 {
            pos += 1;
            continue;
        }
        if code == 255 {
            break;
        }
        let olen = area[pos + 1] as usize;
        let val = &area[pos + 2..pos + 2 + olen];
        if let Some(last) = raw_tlvs.last_mut().filter(|(c, _)| *c == code && code >= 128) {
            last.1.extend_from_slice(val);
        } else {
            raw_tlvs.push((code, val.to_vec()));
        }
        pos += 2 + olen;
    }

    let mut out = Vec::with_capacity(raw_tlvs.len());
    for (code, data) in raw_tlvs {
        let opt = match code {
            1 => {
                if data.len() != 4 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::SubnetMask([data[0], data[1], data[2], data[3]])
            }
            3 => {
                if data.is_empty() || data.len() % 4 != 0 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::Routers(
                    data.chunks_exact(4)
                        .map(|c| [c[0], c[1], c[2], c[3]])
                        .collect(),
                )
            }
            6 => {
                if data.is_empty() || data.len() % 4 != 0 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::DnsServers(
                    data.chunks_exact(4)
                        .map(|c| [c[0], c[1], c[2], c[3]])
                        .collect(),
                )
            }
            12 => {
                let s = core::str::from_utf8(&data).map_err(|_| DhcpError::BadLength)?;
                DhcpOption::HostName(String::from(s))
            }
            50 => {
                if data.len() != 4 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::RequestedIp([data[0], data[1], data[2], data[3]])
            }
            51 => {
                if data.len() != 4 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::LeaseTime(BigEndian::read_u32(&data))
            }
            52 => DhcpOption::Overload(data[0]),
            53 => DhcpOption::MsgType(data[0]),
            54 => {
                if data.len() != 4 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::ServerId([data[0], data[1], data[2], data[3]])
            }
            55 => DhcpOption::ParamReqList(data),
            57 => {
                if data.len() != 2 {
                    return Err(DhcpError::BadLength);
                }
                DhcpOption::MaxMsgSize(BigEndian::read_u16(&data))
            }
            61 => DhcpOption::ClientId(data),
            82 => DhcpOption::RelayAgentInfo(parse_option_82(&data)?),
            121 => DhcpOption::ClasslessRoutes(parse_option_121(&data)?),
            _ => DhcpOption::VendorRaw(code, data),
        };
        out.push(opt);
    }
    Ok((out, overload as u8))
}

pub fn decode_dhcp_packet(raw: &[u8]) -> Result<DhcpPacket, DhcpError> {
    if raw.len() < BOOTP_HDR_LEN + 4 {
        return Err(DhcpError::Truncated);
    }
    if raw[236..240] != DHCP_COOKIE {
        let cookie_val = BigEndian::read_i32(&raw[236..240]);
        unsafe {
            let _ = dhcp_raise_bad_cookie(cookie_val);
        }
        return Err(DhcpError::BadCookie);
    }

    let mut ciaddr = [0u8; 4];
    let mut yiaddr = [0u8; 4];
    let mut siaddr = [0u8; 4];
    let mut giaddr = [0u8; 4];
    let mut chaddr = [0u8; 16];
    let mut sname = [0u8; 64];
    let mut file = [0u8; 128];
    ciaddr.copy_from_slice(&raw[12..16]);
    yiaddr.copy_from_slice(&raw[16..20]);
    siaddr.copy_from_slice(&raw[20..24]);
    giaddr.copy_from_slice(&raw[24..28]);
    chaddr.copy_from_slice(&raw[28..44]);
    sname.copy_from_slice(&raw[44..108]);
    file.copy_from_slice(&raw[108..236]);

    let (options, overload) = decode_tlv_area(&raw[240..])?;
    let file_options = if (overload & 1) != 0 {
        decode_tlv_area(&file)?.0
    } else {
        Vec::new()
    };
    let sname_options = if (overload & 2) != 0 {
        decode_tlv_area(&sname)?.0
    } else {
        Vec::new()
    };

    Ok(DhcpPacket {
        op: raw[0],
        htype: raw[1],
        hlen: raw[2],
        hops: raw[3],
        xid: BigEndian::read_u32(&raw[4..8]),
        secs: BigEndian::read_u16(&raw[8..10]),
        flags: BigEndian::read_u16(&raw[10..12]),
        ciaddr,
        yiaddr,
        siaddr,
        giaddr,
        chaddr,
        sname,
        file,
        options,
        file_options,
        sname_options,
    })
}

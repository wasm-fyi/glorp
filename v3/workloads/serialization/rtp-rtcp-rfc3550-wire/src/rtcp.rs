use byteorder::{BigEndian, ReadBytesExt, WriteBytesExt};
use smallvec::SmallVec;
use std::io::Cursor;

#[link(wasm_import_module = "rtp_v3")]
extern "C" {
    fn rtcp_dispatch_v3(kind: i32, ptr: *const u8, len: u32) -> u64;
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReceptionReport {
    pub ssrc: u32,
    pub fraction_lost: u8,
    pub cumulative_lost: i32, // 24-bit signed
    pub extended_highest_seq: u32,
    pub interarrival_jitter: u32,
    pub lsr: u32,
    pub dlsr: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SenderReport {
    pub ssrc: u32,
    pub ntp_msw: u32,
    pub ntp_lsw: u32,
    pub rtp_timestamp: u32,
    pub sender_packet_count: u32,
    pub sender_octet_count: u32,
    pub reports: SmallVec<[ReceptionReport; 8]>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReceiverReport {
    pub ssrc: u32,
    pub reports: SmallVec<[ReceptionReport; 8]>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SdesItem {
    pub item_type: u8, // 1=CNAME, 2=NAME, 3=EMAIL, 6=TOOL, 7=NOTE
    pub value: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SdesChunk {
    pub ssrc: u32,
    pub items: SmallVec<[SdesItem; 4]>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ByePacket {
    pub ssrcs: SmallVec<[u32; 4]>,
    pub reason: Option<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RtcpPacket {
    Sr(SenderReport),
    Rr(ReceiverReport),
    Sdes(Vec<SdesChunk>),
    Bye(ByePacket),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RtcpError {
    TruncatedPacket,
    UnsupportedVersion(u8),
    LengthMismatch,
    UnknownPayloadType(u8),
    CompoundMustStartWithSrOrRr,
}

fn write_report_block(out: &mut Vec<u8>, r: &ReceptionReport) {
    let _ = out.write_u32::<BigEndian>(r.ssrc);
    let clamped = r.cumulative_lost.clamp(-0x80_0000, 0x7f_ffff) as u32 & 0x00ff_ffff;
    let word = ((r.fraction_lost as u32) << 24) | clamped;
    let _ = out.write_u32::<BigEndian>(word);
    let _ = out.write_u32::<BigEndian>(r.extended_highest_seq);
    let _ = out.write_u32::<BigEndian>(r.interarrival_jitter);
    let _ = out.write_u32::<BigEndian>(r.lsr);
    let _ = out.write_u32::<BigEndian>(r.dlsr);
}

fn read_report_block(buf: &[u8]) -> ReceptionReport {
    let mut cur = Cursor::new(buf);
    let ssrc = cur.read_u32::<BigEndian>().unwrap();
    let word = cur.read_u32::<BigEndian>().unwrap();
    let fraction_lost = (word >> 24) as u8;
    let raw_lost = word & 0x00ff_ffff;
    let cumulative_lost = if (raw_lost & 0x0080_0000) != 0 {
        (raw_lost | 0xff00_0000) as i32
    } else {
        raw_lost as i32
    };
    let extended_highest_seq = cur.read_u32::<BigEndian>().unwrap();
    let interarrival_jitter = cur.read_u32::<BigEndian>().unwrap();
    let lsr = cur.read_u32::<BigEndian>().unwrap();
    let dlsr = cur.read_u32::<BigEndian>().unwrap();
    ReceptionReport {
        ssrc,
        fraction_lost,
        cumulative_lost,
        extended_highest_seq,
        interarrival_jitter,
        lsr,
        dlsr,
    }
}

pub fn encode_compound_rtcp(packets: &[RtcpPacket], out: &mut Vec<u8>) {
    for pkt in packets {
        let start = out.len();
        match pkt {
            RtcpPacket::Sr(sr) => {
                let rc = sr.reports.len().min(31) as u8;
                out.push(0x80 | rc);
                out.push(200);
                let _ = out.write_u16::<BigEndian>(0); // placeholder
                let _ = out.write_u32::<BigEndian>(sr.ssrc);
                let _ = out.write_u32::<BigEndian>(sr.ntp_msw);
                let _ = out.write_u32::<BigEndian>(sr.ntp_lsw);
                let _ = out.write_u32::<BigEndian>(sr.rtp_timestamp);
                let _ = out.write_u32::<BigEndian>(sr.sender_packet_count);
                let _ = out.write_u32::<BigEndian>(sr.sender_octet_count);
                for r in sr.reports.iter().take(31) {
                    write_report_block(out, r);
                }
            }
            RtcpPacket::Rr(rr) => {
                let rc = rr.reports.len().min(31) as u8;
                out.push(0x80 | rc);
                out.push(201);
                let _ = out.write_u16::<BigEndian>(0);
                let _ = out.write_u32::<BigEndian>(rr.ssrc);
                for r in rr.reports.iter().take(31) {
                    write_report_block(out, r);
                }
            }
            RtcpPacket::Sdes(chunks) => {
                let sc = chunks.len().min(31) as u8;
                out.push(0x80 | sc);
                out.push(202);
                let _ = out.write_u16::<BigEndian>(0);
                for ch in chunks.iter().take(31) {
                    let _ = out.write_u32::<BigEndian>(ch.ssrc);
                    for item in &ch.items {
                        let vlen = item.value.len().min(255);
                        out.push(item.item_type);
                        out.push(vlen as u8);
                        out.extend_from_slice(&item.value[..vlen]);
                    }
                    out.push(0); // END item
                    while (out.len() - start) % 4 != 0 {
                        out.push(0);
                    }
                }
            }
            RtcpPacket::Bye(bye) => {
                let sc = bye.ssrcs.len().min(31) as u8;
                out.push(0x80 | sc);
                out.push(203);
                let _ = out.write_u16::<BigEndian>(0);
                for &s in bye.ssrcs.iter().take(31) {
                    let _ = out.write_u32::<BigEndian>(s);
                }
                if let Some(reason) = &bye.reason {
                    let rlen = reason.len().min(255);
                    out.push(rlen as u8);
                    out.extend_from_slice(&reason[..rlen]);
                    while (out.len() - start) % 4 != 0 {
                        out.push(0);
                    }
                }
            }
        }
        let words = ((out.len() - start) / 4).saturating_sub(1) as u16;
        out[start + 2] = (words >> 8) as u8;
        out[start + 3] = (words & 0xff) as u8;
    }
}

pub fn decode_compound_rtcp(buf: &[u8]) -> Result<(Vec<RtcpPacket>, u64), RtcpError> {
    let mut off = 0usize;
    let mut packets = Vec::new();
    let mut dispatch_digest = 0x517c_c1b7_2722_0a95u64;

    while off < buf.len() {
        if buf.len() - off < 4 {
            return Err(RtcpError::TruncatedPacket);
        }
        let b0 = buf[off];
        let pt = buf[off + 1];
        let version = b0 >> 6;
        if version != 2 {
            return Err(RtcpError::UnsupportedVersion(version));
        }
        if packets.is_empty() && pt != 200 && pt != 201 {
            return Err(RtcpError::CompoundMustStartWithSrOrRr);
        }
        let count = (b0 & 0x1f) as usize;
        let len_words = u16::from_be_bytes([buf[off + 2], buf[off + 3]]) as usize;
        let pkt_bytes = (len_words + 1) * 4;
        if buf.len() - off < pkt_bytes {
            return Err(RtcpError::LengthMismatch);
        }
        let slice = &buf[off..off + pkt_bytes];

        let kind = match pt {
            200 => 0,
            201 => 1,
            202 => 2,
            203 => 3,
            other => return Err(RtcpError::UnknownPayloadType(other)),
        };
        let d = unsafe { rtcp_dispatch_v3(kind, slice.as_ptr(), slice.len() as u32) };
        dispatch_digest = dispatch_digest.rotate_left(7) ^ d;

        match pt {
            200 => {
                if slice.len() < 28 + count * 24 {
                    return Err(RtcpError::LengthMismatch);
                }
                let mut cur = Cursor::new(&slice[4..28]);
                let ssrc = cur.read_u32::<BigEndian>().unwrap();
                let ntp_msw = cur.read_u32::<BigEndian>().unwrap();
                let ntp_lsw = cur.read_u32::<BigEndian>().unwrap();
                let rtp_timestamp = cur.read_u32::<BigEndian>().unwrap();
                let sender_packet_count = cur.read_u32::<BigEndian>().unwrap();
                let sender_octet_count = cur.read_u32::<BigEndian>().unwrap();
                let mut reports = SmallVec::new();
                for i in 0..count {
                    reports.push(read_report_block(&slice[28 + i * 24..28 + (i + 1) * 24]));
                }
                packets.push(RtcpPacket::Sr(SenderReport {
                    ssrc,
                    ntp_msw,
                    ntp_lsw,
                    rtp_timestamp,
                    sender_packet_count,
                    sender_octet_count,
                    reports,
                }));
            }
            201 => {
                if slice.len() < 8 + count * 24 {
                    return Err(RtcpError::LengthMismatch);
                }
                let ssrc = u32::from_be_bytes([slice[4], slice[5], slice[6], slice[7]]);
                let mut reports = SmallVec::new();
                for i in 0..count {
                    reports.push(read_report_block(&slice[8 + i * 24..8 + (i + 1) * 24]));
                }
                packets.push(RtcpPacket::Rr(ReceiverReport { ssrc, reports }));
            }
            202 => {
                let mut chunks = Vec::with_capacity(count);
                let mut p = 4usize;
                for _ in 0..count {
                    if p + 4 > slice.len() {
                        return Err(RtcpError::TruncatedPacket);
                    }
                    let ssrc = u32::from_be_bytes([slice[p], slice[p + 1], slice[p + 2], slice[p + 3]]);
                    p += 4;
                    let mut items = SmallVec::new();
                    loop {
                        if p >= slice.len() {
                            return Err(RtcpError::TruncatedPacket);
                        }
                        let t = slice[p];
                        if t == 0 {
                            p += 1;
                            p = (p + 3) & !3;
                            break;
                        }
                        if p + 2 > slice.len() {
                            return Err(RtcpError::TruncatedPacket);
                        }
                        let ilen = slice[p + 1] as usize;
                        p += 2;
                        if p + ilen > slice.len() {
                            return Err(RtcpError::TruncatedPacket);
                        }
                        items.push(SdesItem {
                            item_type: t,
                            value: slice[p..p + ilen].to_vec(),
                        });
                        p += ilen;
                    }
                    chunks.push(SdesChunk { ssrc, items });
                }
                packets.push(RtcpPacket::Sdes(chunks));
            }
            203 => {
                if slice.len() < 4 + count * 4 {
                    return Err(RtcpError::LengthMismatch);
                }
                let mut ssrcs = SmallVec::new();
                let mut p = 4usize;
                for _ in 0..count {
                    ssrcs.push(u32::from_be_bytes([slice[p], slice[p + 1], slice[p + 2], slice[p + 3]]));
                    p += 4;
                }
                let reason = if p < slice.len() {
                    let rlen = slice[p] as usize;
                    p += 1;
                    if p + rlen > slice.len() {
                        return Err(RtcpError::LengthMismatch);
                    }
                    Some(slice[p..p + rlen].to_vec())
                } else {
                    None
                };
                packets.push(RtcpPacket::Bye(ByePacket { ssrcs, reason }));
            }
            _ => unreachable!(),
        }
        off += pkt_bytes;
    }

    Ok((packets, dispatch_digest))
}

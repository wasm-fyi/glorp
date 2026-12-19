mod rtcp;
mod rtp;

use crc32fast::Hasher as Crc32Hasher;
use rtcp::{
    decode_compound_rtcp, encode_compound_rtcp, ByePacket, ReceiverReport, ReceptionReport,
    RtcpError, RtcpPacket, SdesChunk, SdesItem, SenderReport,
};
use rtp::{RtpError, RtpExtension, RtpPacket, RtpReceiverSource};
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rng = 0x3550_3550_aa55_1234u64;
    let mut acc = 0xcbf2_9ce4_8422_2325u64;

    let sender_ssrcs = [0x1122_3344u32, 0x5566_7788u32, 0x99aa_bbccu32];
    let receiver_ssrc = 0xdead_c0deu32;

    let mut wire = Vec::with_capacity(2048);
    let mut reports = SmallVec::<[ReceptionReport; 8]>::new();

    for (stream_idx, &ssrc) in sender_ssrcs.iter().enumerate() {
        let base_seq: u16 = 65520u16.wrapping_add((stream_idx as u16) * 7);
        let mut rx = RtpReceiverSource::new(ssrc, base_seq);
        let mut pkt_cnt = 0u32;
        let mut octet_cnt = 0u32;
        let mut last_ts = 90_000u32.wrapping_add((stream_idx as u32) * 48_000);

        for i in 0u16..48 {
            let seq = base_seq.wrapping_add(i);
            // Simulate realistic network loss on deterministic sequence indices
            let dropped = (i % 13 == 5) || (stream_idx == 1 && i == 22);
            let ts = 90_000u32.wrapping_add((i as u32) * 160 + (stream_idx as u32) * 48_000);
            last_ts = ts;

            let payload_len = 64 + ((splitmix64(&mut rng) as usize) % 96);
            let mut payload = Vec::with_capacity(payload_len);
            for _ in 0..payload_len {
                payload.push((splitmix64(&mut rng) >> 24) as u8);
            }

            let mut csrc = SmallVec::new();
            if stream_idx == 0 {
                csrc.push(0xaaaa_0001);
                csrc.push(0xaaaa_0002);
            }

            let extension = if i % 4 == 0 {
                let mut words = SmallVec::new();
                words.push(0x1002_0000 | (i as u32));
                words.push(ssrc ^ (ts >> 2));
                Some(RtpExtension {
                    profile: 0xbede,
                    words,
                })
            } else {
                None
            };

            let pkt = RtpPacket {
                version: 2,
                padding_len: if i % 6 == 0 { 4 } else { 0 },
                marker: i == 0 || i == 47,
                payload_type: if stream_idx == 0 { 96 } else { 98 },
                sequence_number: seq,
                timestamp: ts,
                ssrc,
                csrc,
                extension,
                payload,
            };

            wire.clear();
            pkt.encode(&mut wire);
            let mut crc = Crc32Hasher::new();
            crc.update(&wire);
            acc ^= (crc.finalize() as u64) << ((i % 4) * 8);

            if dropped {
                continue;
            }

            let decoded = RtpPacket::decode(&wire).expect("valid rtp");
            if decoded != pkt {
                return 0xbad0_0001;
            }

            let jitter_delta = ((splitmix64(&mut rng) & 0x1f) as u32).wrapping_sub(15);
            let arrival = ts.wrapping_add(1200).wrapping_add(jitter_delta);
            if rx.on_packet(decoded.sequence_number, decoded.timestamp, arrival) {
                pkt_cnt += 1;
                octet_cnt += decoded.payload.len() as u32;
            }
            acc = acc.wrapping_mul(1099511628211) ^ xxh64(&wire, seq as u64);
        }

        let (fraction_lost, cumulative_lost) = rx.snapshot_loss();
        reports.push(ReceptionReport {
            ssrc,
            fraction_lost,
            cumulative_lost,
            extended_highest_seq: rx.extended_max_seq(),
            interarrival_jitter: rx.jitter(),
            lsr: 0x7a8b_9c0d ^ (stream_idx as u32),
            dlsr: 1024 + (stream_idx as u32) * 256,
        });

        // Build and round-trip compound RTCP: SR + SDES
        let sr = SenderReport {
            ssrc,
            ntp_msw: 0xe684_1100 + stream_idx as u32,
            ntp_lsw: 0x4000_0000 ^ octet_cnt,
            rtp_timestamp: last_ts,
            sender_packet_count: pkt_cnt,
            sender_octet_count: octet_cnt,
            reports: reports.clone(),
        };
        let mut sdes_items = SmallVec::new();
        sdes_items.push(SdesItem {
            item_type: 1,
            value: format!("glorp-media-{}@rtp.local", stream_idx).into_bytes(),
        });
        sdes_items.push(SdesItem {
            item_type: 6,
            value: b"glorp-rfc3550/1.0".to_vec(),
        });
        let compound = vec![
            RtcpPacket::Sr(sr),
            RtcpPacket::Sdes(vec![SdesChunk {
                ssrc,
                items: sdes_items,
            }]),
        ];
        wire.clear();
        encode_compound_rtcp(&compound, &mut wire);
        let (parsed, digest) = decode_compound_rtcp(&wire).expect("valid sr+sdes");
        if parsed != compound {
            return 0xbad0_0002;
        }
        acc ^= digest ^ xxh64(&wire, ssrc as u64);
    }

    // Build and round-trip compound RR + SDES + BYE
    let mut bye_ssrcs = SmallVec::new();
    bye_ssrcs.push(sender_ssrcs[0]);
    bye_ssrcs.push(sender_ssrcs[2]);
    let rr_compound = vec![
        RtcpPacket::Rr(ReceiverReport {
            ssrc: receiver_ssrc,
            reports,
        }),
        RtcpPacket::Sdes(vec![SdesChunk {
            ssrc: receiver_ssrc,
            items: {
                let mut v = SmallVec::new();
                v.push(SdesItem {
                    item_type: 1,
                    value: b"rx@glorp.local".to_vec(),
                });
                v
            },
        }]),
        RtcpPacket::Bye(ByePacket {
            ssrcs: bye_ssrcs,
            reason: Some(b"session complete".to_vec()),
        }),
    ];
    wire.clear();
    encode_compound_rtcp(&rr_compound, &mut wire);
    let (parsed_rr, digest_rr) = decode_compound_rtcp(&wire).expect("valid rr+sdes+bye");
    if parsed_rr != rr_compound {
        return 0xbad0_0003;
    }
    acc = acc.rotate_left(13) ^ digest_rr ^ xxh64(&wire, 0x3550);

    // Negative validation checks
    let bad_rtp = [0x40u8, 96, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1]; // V=1
    if RtpPacket::decode(&bad_rtp) != Err(RtpError::UnsupportedVersion(1)) {
        return 0xbad0_0004;
    }
    let bad_rtcp = [0x81u8, 202, 0, 1, 0, 0, 0, 1]; // starts with SDES instead of SR/RR
    if decode_compound_rtcp(&bad_rtcp) != Err(RtcpError::CompoundMustStartWithSrOrRr) {
        return 0xbad0_0005;
    }

    acc
}

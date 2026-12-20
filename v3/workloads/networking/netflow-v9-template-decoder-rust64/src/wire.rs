use crate::aggregator::{DecodedFlow, FlowAggregator};
use crate::fields::{read_ipv4_as_u128, read_ipv6_as_u128, read_uint_be, FieldDef, IeId};
use crate::schema::{TemplateCache, TemplateKey, TemplateSchema};
use alloc::vec::Vec;
use byteorder::{BigEndian, ByteOrder};
use smallvec::SmallVec;
use xxhash_rust::xxh64::xxh64;

#[derive(Clone)]
struct PendingSet {
    key: TemplateKey,
    payload: Vec<u8>,
}

pub struct NetflowCollector {
    pub cache: TemplateCache,
    pub agg: FlowAggregator,
    pending: Vec<PendingSet>,
    generation: u32,
    pub packets_v9: u32,
    pub packets_ipfix: u32,
    pub pending_queued: u32,
    pub pending_flushed: u32,
    pub decode_errors: u32,
}

impl NetflowCollector {
    pub fn new() -> Self {
        Self {
            cache: TemplateCache::new(),
            agg: FlowAggregator::new(),
            pending: Vec::with_capacity(32),
            generation: 0,
            packets_v9: 0,
            packets_ipfix: 0,
            pending_queued: 0,
            pending_flushed: 0,
            decode_errors: 0,
        }
    }

    pub fn process_packet(&mut self, pkt: &[u8]) -> bool {
        if pkt.len() < 4 {
            self.decode_errors += 1;
            return false;
        }
        let version = BigEndian::read_u16(&pkt[0..2]);
        match version {
            9 => self.process_v9(pkt),
            10 => self.process_ipfix(pkt),
            _ => {
                self.decode_errors += 1;
                false
            }
        }
    }

    fn process_v9(&mut self, pkt: &[u8]) -> bool {
        // NetFlow v9 header: 20 bytes
        if pkt.len() < 20 {
            self.decode_errors += 1;
            return false;
        }
        let count = BigEndian::read_u16(&pkt[2..4]) as usize;
        let _sys_uptime = BigEndian::read_u32(&pkt[4..8]);
        let _unix_secs = BigEndian::read_u32(&pkt[8..12]);
        let _seq = BigEndian::read_u32(&pkt[12..16]);
        let source_id = BigEndian::read_u32(&pkt[16..20]);

        self.packets_v9 += 1;
        let mut off = 20usize;
        let mut sets_seen = 0usize;

        while off + 4 <= pkt.len() && sets_seen < count {
            let flowset_id = BigEndian::read_u16(&pkt[off..off + 2]);
            let flowset_len = BigEndian::read_u16(&pkt[off + 2..off + 4]) as usize;
            if flowset_len < 4 || off + flowset_len > pkt.len() {
                self.decode_errors += 1;
                return false;
            }
            let body = &pkt[off + 4..off + flowset_len];
            match flowset_id {
                0 => self.parse_v9_template_flowset(source_id, body),
                1 => self.parse_v9_options_template_flowset(source_id, body),
                id if id >= 256 => {
                    let key = TemplateKey {
                        obs_domain: source_id,
                        template_id: id,
                        version: 9,
                    };
                    self.decode_or_queue_data_set(key, body);
                }
                _ => {
                    self.decode_errors += 1;
                }
            }
            off += flowset_len;
            sets_seen += 1;
        }
        true
    }

    fn process_ipfix(&mut self, pkt: &[u8]) -> bool {
        // IPFIX header: 16 bytes
        if pkt.len() < 16 {
            self.decode_errors += 1;
            return false;
        }
        let msg_len = BigEndian::read_u16(&pkt[2..4]) as usize;
        if msg_len < 16 || msg_len > pkt.len() {
            self.decode_errors += 1;
            return false;
        }
        let _export_time = BigEndian::read_u32(&pkt[4..8]);
        let _seq = BigEndian::read_u32(&pkt[8..12]);
        let obs_domain = BigEndian::read_u32(&pkt[12..16]);

        self.packets_ipfix += 1;
        let mut off = 16usize;
        while off + 4 <= msg_len {
            let set_id = BigEndian::read_u16(&pkt[off..off + 2]);
            let set_len = BigEndian::read_u16(&pkt[off + 2..off + 4]) as usize;
            if set_len < 4 || off + set_len > msg_len {
                self.decode_errors += 1;
                return false;
            }
            let body = &pkt[off + 4..off + set_len];
            match set_id {
                2 => self.parse_ipfix_template_set(obs_domain, body),
                3 => self.parse_ipfix_options_template_set(obs_domain, body),
                id if id >= 256 => {
                    let key = TemplateKey {
                        obs_domain,
                        template_id: id,
                        version: 10,
                    };
                    self.decode_or_queue_data_set(key, body);
                }
                _ => {
                    self.decode_errors += 1;
                }
            }
            off += set_len;
        }
        true
    }

    fn parse_v9_template_flowset(&mut self, source_id: u32, body: &[u8]) {
        let mut off = 0usize;
        while off + 4 <= body.len() {
            let tid = BigEndian::read_u16(&body[off..off + 2]);
            let fcount = BigEndian::read_u16(&body[off + 2..off + 4]) as usize;
            off += 4;
            if tid < 256 || fcount == 0 || off + fcount * 4 > body.len() {
                break;
            }
            let mut fields = SmallVec::with_capacity(fcount);
            for _ in 0..fcount {
                let raw_id = BigEndian::read_u16(&body[off..off + 2]);
                let length = BigEndian::read_u16(&body[off + 2..off + 4]);
                off += 4;
                fields.push(FieldDef {
                    raw_id,
                    ie: IeId::from_u16(raw_id),
                    length,
                    enterprise: 0,
                    fixed_offset: 0,
                    is_scope: false,
                });
            }
            let key = TemplateKey {
                obs_domain: source_id,
                template_id: tid,
                version: 9,
            };
            self.install_template(key, false, 0, fields);
        }
    }

    fn parse_v9_options_template_flowset(&mut self, source_id: u32, body: &[u8]) {
        let mut off = 0usize;
        while off + 6 <= body.len() {
            let tid = BigEndian::read_u16(&body[off..off + 2]);
            let scope_bytes = BigEndian::read_u16(&body[off + 2..off + 4]) as usize;
            let opt_bytes = BigEndian::read_u16(&body[off + 4..off + 6]) as usize;
            off += 6;
            if tid < 256 || off + scope_bytes + opt_bytes > body.len() {
                break;
            }
            let scope_cnt = scope_bytes / 4;
            let opt_cnt = opt_bytes / 4;
            let mut fields = SmallVec::with_capacity(scope_cnt + opt_cnt);
            for i in 0..(scope_cnt + opt_cnt) {
                let raw_id = BigEndian::read_u16(&body[off..off + 2]);
                let length = BigEndian::read_u16(&body[off + 2..off + 4]);
                off += 4;
                fields.push(FieldDef {
                    raw_id,
                    ie: IeId::from_u16(raw_id),
                    length,
                    enterprise: 0,
                    fixed_offset: 0,
                    is_scope: i < scope_cnt,
                });
            }
            let key = TemplateKey {
                obs_domain: source_id,
                template_id: tid,
                version: 9,
            };
            self.install_template(key, true, scope_cnt as u16, fields);
        }
    }

    fn parse_ipfix_template_set(&mut self, obs_domain: u32, body: &[u8]) {
        let mut off = 0usize;
        while off + 4 <= body.len() {
            let tid = BigEndian::read_u16(&body[off..off + 2]);
            let fcount = BigEndian::read_u16(&body[off + 2..off + 4]) as usize;
            off += 4;
            if tid < 256 || fcount == 0 {
                break;
            }
            let mut fields = SmallVec::with_capacity(fcount);
            for _ in 0..fcount {
                if off + 4 > body.len() {
                    return;
                }
                let raw_flag_id = BigEndian::read_u16(&body[off..off + 2]);
                let length = BigEndian::read_u16(&body[off + 2..off + 4]);
                off += 4;
                let has_ent = (raw_flag_id & 0x8000) != 0;
                let raw_id = raw_flag_id & 0x7FFF;
                let enterprise = if has_ent {
                    if off + 4 > body.len() {
                        return;
                    }
                    let pen = BigEndian::read_u32(&body[off..off + 4]);
                    off += 4;
                    pen
                } else {
                    0
                };
                fields.push(FieldDef {
                    raw_id,
                    ie: if enterprise == 0 {
                        IeId::from_u16(raw_id)
                    } else {
                        IeId::Unknown
                    },
                    length,
                    enterprise,
                    fixed_offset: 0,
                    is_scope: false,
                });
            }
            let key = TemplateKey {
                obs_domain,
                template_id: tid,
                version: 10,
            };
            self.install_template(key, false, 0, fields);
        }
    }

    fn parse_ipfix_options_template_set(&mut self, obs_domain: u32, body: &[u8]) {
        let mut off = 0usize;
        while off + 6 <= body.len() {
            let tid = BigEndian::read_u16(&body[off..off + 2]);
            let fcount = BigEndian::read_u16(&body[off + 2..off + 4]) as usize;
            let scope_count = BigEndian::read_u16(&body[off + 4..off + 6]) as usize;
            off += 6;
            if tid < 256 || fcount == 0 || scope_count == 0 {
                break;
            }
            let mut fields = SmallVec::with_capacity(fcount);
            for idx in 0..fcount {
                if off + 4 > body.len() {
                    return;
                }
                let raw_flag_id = BigEndian::read_u16(&body[off..off + 2]);
                let length = BigEndian::read_u16(&body[off + 2..off + 4]);
                off += 4;
                let has_ent = (raw_flag_id & 0x8000) != 0;
                let raw_id = raw_flag_id & 0x7FFF;
                let enterprise = if has_ent {
                    if off + 4 > body.len() {
                        return;
                    }
                    let pen = BigEndian::read_u32(&body[off..off + 4]);
                    off += 4;
                    pen
                } else {
                    0
                };
                fields.push(FieldDef {
                    raw_id,
                    ie: if enterprise == 0 {
                        IeId::from_u16(raw_id)
                    } else {
                        IeId::Unknown
                    },
                    length,
                    enterprise,
                    fixed_offset: 0,
                    is_scope: idx < scope_count,
                });
            }
            let key = TemplateKey {
                obs_domain,
                template_id: tid,
                version: 10,
            };
            self.install_template(key, true, scope_count as u16, fields);
        }
    }

    fn install_template(
        &mut self,
        key: TemplateKey,
        is_options: bool,
        scope_count: u16,
        fields: SmallVec<[FieldDef; 16]>,
    ) {
        self.generation += 1;
        let schema = TemplateSchema::compile(key, is_options, scope_count, fields, self.generation);
        self.cache.upsert(schema);

        // Flush any buffered out-of-order data flowsets matching this template key
        let mut i = 0usize;
        while i < self.pending.len() {
            if self.pending[i].key == key {
                let p = self.pending.swap_remove(i);
                self.pending_flushed += 1;
                if let Some(schema) = self.cache.get(&key).cloned() {
                    self.decode_data_with_schema(&schema, &p.payload);
                }
            } else {
                i += 1;
            }
        }
    }

    fn decode_or_queue_data_set(&mut self, key: TemplateKey, body: &[u8]) {
        if let Some(schema) = self.cache.get(&key).cloned() {
            self.decode_data_with_schema(&schema, body);
        } else if self.pending.len() < 128 {
            self.pending_queued += 1;
            self.pending.push(PendingSet {
                key,
                payload: body.to_vec(),
            });
        }
    }

    fn decode_data_with_schema(&mut self, schema: &TemplateSchema, body: &[u8]) {
        let mut off = 0usize;
        if !schema.has_varlen {
            let rec_len = schema.fixed_record_len as usize;
            if rec_len == 0 {
                return;
            }
            while off + rec_len <= body.len() {
                let rec = &body[off..off + rec_len];
                if schema.is_options {
                    self.decode_options_record_fixed(schema, rec);
                } else {
                    self.decode_flow_record_fixed(schema, rec);
                }
                off += rec_len;
            }
        } else {
            // IPFIX variable-length record decoding
            while off < body.len() {
                // Check if remaining bytes are padding (less than minimum fixed fields)
                if body.len() - off < (schema.fixed_record_len as usize).max(1) {
                    break;
                }
                let start_off = off;
                let mut flow = DecodedFlow::empty(schema.key.obs_domain, schema.key.template_id);
                let mut ok = true;
                for f in &schema.fields {
                    let slice = if f.length == 0xFFFF {
                        if off >= body.len() {
                            ok = false;
                            break;
                        }
                        let len0 = body[off] as usize;
                        off += 1;
                        let vlen = if len0 < 255 {
                            len0
                        } else {
                            if off + 2 > body.len() {
                                ok = false;
                                break;
                            }
                            let l = BigEndian::read_u16(&body[off..off + 2]) as usize;
                            off += 2;
                            l
                        };
                        if off + vlen > body.len() {
                            ok = false;
                            break;
                        }
                        let s = &body[off..off + vlen];
                        off += vlen;
                        s
                    } else {
                        let flen = f.length as usize;
                        if off + flen > body.len() {
                            ok = false;
                            break;
                        }
                        let s = &body[off..off + flen];
                        off += flen;
                        s
                    };
                    apply_field(&mut flow, f, slice);
                }
                if !ok || off == start_off {
                    break;
                }
                if !schema.is_options {
                    self.agg.ingest(&flow);
                }
            }
        }
    }

    fn decode_options_record_fixed(&mut self, schema: &TemplateSchema, rec: &[u8]) {
        let mut sampler_id: u16 = 0;
        let mut interval: u32 = 1;
        for f in &schema.fields {
            let s = &rec[f.fixed_offset as usize..f.fixed_offset as usize + f.length as usize];
            match f.ie {
                IeId::FlowSamplerId => sampler_id = read_uint_be(s) as u16,
                IeId::FlowSamplerRandomInterval | IeId::SamplingPacketInterval => {
                    interval = read_uint_be(s) as u32;
                }
                _ => {}
            }
        }
        self.agg
            .update_sampler(schema.key.obs_domain, sampler_id, interval);
    }

    fn decode_flow_record_fixed(&mut self, schema: &TemplateSchema, rec: &[u8]) {
        let mut flow = DecodedFlow::empty(schema.key.obs_domain, schema.key.template_id);
        for f in &schema.fields {
            let off = f.fixed_offset as usize;
            let len = f.length as usize;
            apply_field(&mut flow, f, &rec[off..off + len]);
        }
        self.agg.ingest(&flow);
    }
}

#[inline]
fn apply_field(flow: &mut DecodedFlow, f: &FieldDef, slice: &[u8]) {
    match f.ie {
        IeId::InBytes | IeId::OutBytes => flow.bytes = flow.bytes.saturating_add(read_uint_be(slice)),
        IeId::InPkts | IeId::OutPkts => flow.packets = flow.packets.saturating_add(read_uint_be(slice)),
        IeId::Protocol => flow.key.proto = read_uint_be(slice) as u8,
        IeId::SrcTos => flow.tos = read_uint_be(slice) as u8,
        IeId::TcpFlags => flow.tcp_flags |= read_uint_be(slice) as u8,
        IeId::L4SrcPort => flow.key.src_port = read_uint_be(slice) as u16,
        IeId::L4DstPort => flow.key.dst_port = read_uint_be(slice) as u16,
        IeId::Ipv4SrcAddr => {
            flow.key.src_ip = read_ipv4_as_u128(slice);
            flow.key.is_v6 = false;
        }
        IeId::Ipv4DstAddr => {
            flow.key.dst_ip = read_ipv4_as_u128(slice);
            flow.key.is_v6 = false;
        }
        IeId::Ipv6SrcAddr => {
            flow.key.src_ip = read_ipv6_as_u128(slice);
            flow.key.is_v6 = true;
        }
        IeId::Ipv6DstAddr => {
            flow.key.dst_ip = read_ipv6_as_u128(slice);
            flow.key.is_v6 = true;
        }
        IeId::InputSnmp => flow.ingress_if = read_uint_be(slice) as u32,
        IeId::OutputSnmp => flow.egress_if = read_uint_be(slice) as u32,
        IeId::SrcAs => flow.src_as = read_uint_be(slice) as u32,
        IeId::DstAs => flow.dst_as = read_uint_be(slice) as u32,
        IeId::FirstSwitched => flow.first_switched = read_uint_be(slice) as u32,
        IeId::LastSwitched => flow.last_switched = read_uint_be(slice) as u32,
        IeId::SrcVlan => flow.src_vlan = read_uint_be(slice) as u16,
        IeId::FlowSamplerId => flow.sampler_id = read_uint_be(slice) as u16,
        IeId::InterfaceName | IeId::SamplerName => {
            flow.varlen_tag_hash ^= xxh64(slice, f.raw_id as u64);
        }
        _ => {
            if f.enterprise != 0 {
                flow.varlen_tag_hash ^= xxh64(slice, f.enterprise as u64);
            }
        }
    }
}

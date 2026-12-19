use hashbrown::HashMap;

#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct FlowKey {
    pub src_ip: u128,
    pub dst_ip: u128,
    pub src_port: u16,
    pub dst_port: u16,
    pub proto: u8,
    pub is_v6: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct DecodedFlow {
    pub obs_domain: u32,
    pub template_id: u16,
    pub key: FlowKey,
    pub bytes: u64,
    pub packets: u64,
    pub src_as: u32,
    pub dst_as: u32,
    pub ingress_if: u32,
    pub egress_if: u32,
    pub tcp_flags: u8,
    pub tos: u8,
    pub src_vlan: u16,
    pub sampler_id: u16,
    pub first_switched: u32,
    pub last_switched: u32,
    pub varlen_tag_hash: u64,
}

impl DecodedFlow {
    pub fn empty(obs_domain: u32, template_id: u16) -> Self {
        Self {
            obs_domain,
            template_id,
            key: FlowKey {
                src_ip: 0,
                dst_ip: 0,
                src_port: 0,
                dst_port: 0,
                proto: 0,
                is_v6: false,
            },
            bytes: 0,
            packets: 0,
            src_as: 0,
            dst_as: 0,
            ingress_if: 0,
            egress_if: 0,
            tcp_flags: 0,
            tos: 0,
            src_vlan: 0,
            sampler_id: 0,
            first_switched: 0,
            last_switched: 0,
            varlen_tag_hash: 0,
        }
    }
}

#[derive(Clone, Copy, Default, Debug)]
pub struct FlowAgg {
    pub flows: u32,
    pub packets: u64,
    pub bytes: u64,
    pub scaled_bytes: u64,
    pub tcp_flags_or: u8,
    pub last_switched: u32,
}

#[derive(Clone, Copy, Default, Debug)]
pub struct AsPairAgg {
    pub bytes: u64,
    pub packets: u64,
    pub flows: u32,
}

pub struct FlowAggregator {
    pub flows: HashMap<FlowKey, FlowAgg>,
    pub as_matrix: HashMap<(u32, u32), AsPairAgg>,
    pub samplers: HashMap<(u32, u16), u32>,
    pub tcp_flag_hist: [u64; 8],
    pub proto_bytes: [u64; 256],
    pub total_records: u64,
    pub total_options_records: u64,
    pub total_raw_bytes: u64,
    pub total_scaled_bytes: u64,
    pub total_packets: u64,
    pub varlen_digest_acc: u64,
}

impl FlowAggregator {
    pub fn new() -> Self {
        Self {
            flows: HashMap::with_capacity(2048),
            as_matrix: HashMap::with_capacity(512),
            samplers: HashMap::with_capacity(32),
            tcp_flag_hist: [0; 8],
            proto_bytes: [0; 256],
            total_records: 0,
            total_options_records: 0,
            total_raw_bytes: 0,
            total_scaled_bytes: 0,
            total_packets: 0,
            varlen_digest_acc: 0,
        }
    }

    pub fn update_sampler(&mut self, obs_domain: u32, sampler_id: u16, interval: u32) {
        self.total_options_records += 1;
        let rate = if interval == 0 { 1 } else { interval };
        self.samplers.insert((obs_domain, sampler_id), rate);
    }

    pub fn ingest(&mut self, rec: &DecodedFlow) {
        self.total_records += 1;
        let sample_rate = self
            .samplers
            .get(&(rec.obs_domain, rec.sampler_id))
            .copied()
            .unwrap_or(1) as u64;

        let scaled = rec.bytes.saturating_mul(sample_rate);
        self.total_raw_bytes = self.total_raw_bytes.saturating_add(rec.bytes);
        self.total_scaled_bytes = self.total_scaled_bytes.saturating_add(scaled);
        self.total_packets = self.total_packets.saturating_add(rec.packets);
        self.varlen_digest_acc = self
            .varlen_digest_acc
            .wrapping_mul(131)
            .wrapping_add(rec.varlen_tag_hash);

        let entry = self.flows.entry(rec.key).or_default();
        entry.flows += 1;
        entry.packets = entry.packets.saturating_add(rec.packets);
        entry.bytes = entry.bytes.saturating_add(rec.bytes);
        entry.scaled_bytes = entry.scaled_bytes.saturating_add(scaled);
        entry.tcp_flags_or |= rec.tcp_flags;
        if rec.last_switched > entry.last_switched {
            entry.last_switched = rec.last_switched;
        }

        let as_entry = self.as_matrix.entry((rec.src_as, rec.dst_as)).or_default();
        as_entry.flows += 1;
        as_entry.bytes = as_entry.bytes.saturating_add(scaled);
        as_entry.packets = as_entry.packets.saturating_add(rec.packets);

        self.proto_bytes[rec.key.proto as usize] =
            self.proto_bytes[rec.key.proto as usize].saturating_add(scaled);

        if rec.key.proto == 6 {
            for bit in 0..8usize {
                if (rec.tcp_flags & (1u8 << bit)) != 0 {
                    self.tcp_flag_hist[bit] += 1;
                }
            }
        }
    }
}

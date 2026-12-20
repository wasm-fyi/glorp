use byteorder::{BigEndian, ByteOrder};

/// RFC 3954 NetFlow v9 & RFC 7011 IPFIX Information Element IDs.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u16)]
pub enum IeId {
    InBytes = 1,
    InPkts = 2,
    Protocol = 4,
    SrcTos = 5,
    TcpFlags = 6,
    L4SrcPort = 7,
    Ipv4SrcAddr = 8,
    SrcMask = 9,
    InputSnmp = 10,
    L4DstPort = 11,
    Ipv4DstAddr = 12,
    DstMask = 13,
    OutputSnmp = 14,
    Ipv4NextHop = 15,
    SrcAs = 16,
    DstAs = 17,
    LastSwitched = 21,
    FirstSwitched = 22,
    OutBytes = 23,
    OutPkts = 24,
    Ipv6SrcAddr = 27,
    Ipv6DstAddr = 28,
    Ipv6SrcMask = 29,
    Ipv6DstMask = 30,
    FlowSamplerId = 48,
    FlowSamplerMode = 49,
    FlowSamplerRandomInterval = 50,
    SrcVlan = 58,
    DstVlan = 59,
    IpProtocolVersion = 60,
    Direction = 61,
    Ipv6NextHop = 62,
    MplsTopLabel = 70,
    InterfaceName = 82, // IPFIX variable-length string example
    SamplerName = 84,
    FlowEndReason = 136,
    ExporterIpv4Addr = 130,
    SamplingPacketInterval = 305,
    Unknown = 0xFFFF,
}

impl IeId {
    #[inline]
    pub fn from_u16(id: u16) -> Self {
        match id {
            1 => Self::InBytes,
            2 => Self::InPkts,
            4 => Self::Protocol,
            5 => Self::SrcTos,
            6 => Self::TcpFlags,
            7 => Self::L4SrcPort,
            8 => Self::Ipv4SrcAddr,
            9 => Self::SrcMask,
            10 => Self::InputSnmp,
            11 => Self::L4DstPort,
            12 => Self::Ipv4DstAddr,
            13 => Self::DstMask,
            14 => Self::OutputSnmp,
            15 => Self::Ipv4NextHop,
            16 => Self::SrcAs,
            17 => Self::DstAs,
            21 => Self::LastSwitched,
            22 => Self::FirstSwitched,
            23 => Self::OutBytes,
            24 => Self::OutPkts,
            27 => Self::Ipv6SrcAddr,
            28 => Self::Ipv6DstAddr,
            29 => Self::Ipv6SrcMask,
            30 => Self::Ipv6DstMask,
            48 => Self::FlowSamplerId,
            49 => Self::FlowSamplerMode,
            50 => Self::FlowSamplerRandomInterval,
            58 => Self::SrcVlan,
            59 => Self::DstVlan,
            60 => Self::IpProtocolVersion,
            61 => Self::Direction,
            62 => Self::Ipv6NextHop,
            70 => Self::MplsTopLabel,
            82 => Self::InterfaceName,
            84 => Self::SamplerName,
            130 => Self::ExporterIpv4Addr,
            136 => Self::FlowEndReason,
            305 => Self::SamplingPacketInterval,
            _ => Self::Unknown,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct FieldDef {
    pub raw_id: u16,
    pub ie: IeId,
    pub length: u16, // 0xFFFF = IPFIX variable-length
    pub enterprise: u32,
    pub fixed_offset: u16,
    pub is_scope: bool,
}

#[inline]
pub fn read_uint_be(slice: &[u8]) -> u64 {
    match slice.len() {
        1 => slice[0] as u64,
        2 => BigEndian::read_u16(slice) as u64,
        3 => {
            ((slice[0] as u64) << 16) | ((slice[1] as u64) << 8) | (slice[2] as u64)
        }
        4 => BigEndian::read_u32(slice) as u64,
        8 => BigEndian::read_u64(slice),
        _ => {
            let mut acc = 0u64;
            let mut i = 0;
            while i < slice.len() && i < 8 {
                acc = (acc << 8) | (slice[i] as u64);
                i += 1;
            }
            acc
        }
    }
}

#[inline]
pub fn read_ipv4_as_u128(slice: &[u8]) -> u128 {
    if slice.len() == 4 {
        BigEndian::read_u32(slice) as u128
    } else {
        0
    }
}

#[inline]
pub fn read_ipv6_as_u128(slice: &[u8]) -> u128 {
    if slice.len() == 16 {
        BigEndian::read_u128(slice)
    } else {
        0
    }
}

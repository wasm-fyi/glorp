module geneve;
import mem;
import vni_table;

const ushort UDP_PORT_VXLAN = 4789;
const ushort UDP_PORT_GENEVE = 6081;
const ushort ETH_PROTO_TEB = 0x6558;

const ushort OPT_CLASS_OVN = 0x0102;
const ushort OPT_CLASS_SGT = 0x0104;
const ushort OPT_CLASS_FLOW_META = 0x0108;
const ushort OPT_CLASS_INT_TELEM = 0x0109;

const int ERR_OK = 0;
const int ERR_TRUNCATED = -1;
const int ERR_BAD_FLAGS = -2;
const int ERR_BAD_VERSION = -3;
const int ERR_UNKNOWN_CRITICAL_OPT = -4;
const int ERR_UNKNOWN_VNI = -5;
const int ERR_BAD_OPT_LEN = -6;

struct VxlanHeader {
    char flags;
    ushort gbp_id;
    uint vni;
}

struct GeneveHeader {
    char ver;
    char opt_len_bytes;
    bool oam;
    bool critical;
    ushort proto_type;
    uint vni;
}

struct GeneveOption {
    ushort opt_class;
    char opt_type;
    bool is_critical;
    char data_len_bytes;
    char* data;
}

struct GeneveOptIter {
    char* ptr;
    uint remaining;
}

fn bool opt_iter_next(GeneveOptIter* it, GeneveOption* out, int* err_out) {
    if (it.remaining == 0) {
        *err_out = ERR_OK;
        return false;
    }
    if (it.remaining < 4) {
        *err_out = ERR_BAD_OPT_LEN;
        return false;
    }
    out.opt_class = mem::read_be16(it.ptr);
    out.opt_type = it.ptr[2];
    out.is_critical = (out.opt_type & 0x80) != 0;
    char len_words = it.ptr[3] & 0x1F;
    out.data_len_bytes = len_words * 4;
    uint total = 4 + (uint)out.data_len_bytes;
    if (total > it.remaining) {
        *err_out = ERR_BAD_OPT_LEN;
        return false;
    }
    out.data = &it.ptr[4];
    it.ptr += (sz)total;
    it.remaining -= total;
    *err_out = ERR_OK;
    return true;
}

fn bool is_known_opt_class(ushort cls) {
    return cls == OPT_CLASS_OVN || cls == OPT_CLASS_SGT ||
           cls == OPT_CLASS_FLOW_META || cls == OPT_CLASS_INT_TELEM;
}

fn int parse_vxlan(char* buf, uint len, VxlanHeader* hdr) {
    if (len < 8) return ERR_TRUNCATED;
    hdr.flags = buf[0];
    if ((hdr.flags & 0x08) == 0) return ERR_BAD_FLAGS;
    hdr.gbp_id = mem::read_be16(&buf[2]);
    hdr.vni = mem::read_be24(&buf[4]);
    return ERR_OK;
}

fn int parse_geneve(char* buf, uint len, GeneveHeader* hdr) {
    if (len < 8) return ERR_TRUNCATED;
    hdr.ver = (buf[0] >> 6) & 0x03;
    if (hdr.ver != 0) return ERR_BAD_VERSION;
    hdr.opt_len_bytes = (buf[0] & 0x3F) * 4;
    hdr.oam = (buf[1] & 0x80) != 0;
    hdr.critical = (buf[1] & 0x40) != 0;
    hdr.proto_type = mem::read_be16(&buf[2]);
    hdr.vni = mem::read_be24(&buf[4]);
    if (8 + (uint)hdr.opt_len_bytes > len) return ERR_BAD_OPT_LEN;
    return ERR_OK;
}

fn uint write_outer_ip_udp(
    char* out,
    uint src_ip,
    uint dst_ip,
    ushort src_port,
    ushort dst_port,
    uint tunnel_plus_inner_len,
    char dscp
) {
    // 20-byte IPv4 header + 8-byte UDP header
    uint udp_len = 8 + tunnel_plus_inner_len;
    uint ip_len = 20 + udp_len;
    out[0] = 0x45;
    out[1] = dscp;
    mem::write_be16(&out[2], (ushort)ip_len);
    mem::write_be16(&out[4], 0x4242);
    mem::write_be16(&out[6], 0x4000); // DF
    out[8] = 64;
    out[9] = 17; // UDP
    mem::write_be16(&out[10], 0);
    mem::write_be32(&out[12], src_ip);
    mem::write_be32(&out[16], dst_ip);
    mem::write_be16(&out[10], mem::ipv4_checksum(out, 20));

    mem::write_be16(&out[20], src_port);
    mem::write_be16(&out[22], dst_port);
    mem::write_be16(&out[24], (ushort)udp_len);
    mem::write_be16(&out[26], 0); // UDP checksum optional for IPv4 overlay
    return 28;
}

fn uint encap_vxlan(
    vni_table::VniTenant* tenant,
    char* inner_eth,
    uint inner_len,
    bool with_gbp,
    char* out
) {
    ushort src_port = mem::flow_hash_ecmp(inner_eth, inner_len);
    uint hdr_off = write_outer_ip_udp(
        out,
        tenant.local_vtep_ip,
        tenant.remote_vtep_ip,
        src_port,
        UDP_PORT_VXLAN,
        8 + inner_len,
        0x28
    );
    out[hdr_off] = with_gbp ? 0x88 : 0x08;
    out[hdr_off + 1] = 0;
    mem::write_be16(&out[hdr_off + 2], with_gbp ? tenant.policy_tag : 0);
    mem::write_be24(&out[hdr_off + 4], tenant.vni);
    out[hdr_off + 7] = 0;
    mem::memcpy(&out[hdr_off + 8], inner_eth, inner_len);
    return hdr_off + 8 + inner_len;
}

fn uint encap_geneve(
    vni_table::VniTenant* tenant,
    char* inner_eth,
    uint inner_len,
    uint hop_id,
    bool include_critical_sgt,
    char* out
) {
    // Emit 3 TLV options: OVN (8B), SGT (8B), INT Telemetry (12B) -> 28 bytes (7 4B words)
    uint opt_bytes = 28;
    uint tunnel_hdr_len = 8 + opt_bytes;
    ushort src_port = mem::flow_hash_ecmp(inner_eth, inner_len);
    uint off = write_outer_ip_udp(
        out,
        tenant.local_vtep_ip,
        tenant.remote_vtep_ip,
        src_port,
        UDP_PORT_GENEVE,
        tunnel_hdr_len + inner_len,
        0x2E
    );

    out[off] = (char)(opt_bytes / 4); // ver=0, opt_len=7
    out[off + 1] = include_critical_sgt ? 0x40 : 0x00;
    mem::write_be16(&out[off + 2], ETH_PROTO_TEB);
    mem::write_be24(&out[off + 4], tenant.vni);
    out[off + 7] = 0;

    char* opt = &out[off + 8];
    // Option 1: OVN logical port metadata (class 0x0102, type 0x01, len=1 word = 4B)
    mem::write_be16(&opt[0], OPT_CLASS_OVN);
    opt[2] = 0x01;
    opt[3] = 0x01;
    mem::write_be32(&opt[4], (tenant.vrf_id << 16) | (tenant.bridge_domain & 0xFFFF));

    // Option 2: Security Group Tag (critical if requested, class 0x0104, type 0x81 or 0x01, len=1 word)
    mem::write_be16(&opt[8], OPT_CLASS_SGT);
    opt[10] = include_critical_sgt ? 0x81 : 0x01;
    opt[11] = 0x01;
    mem::write_be16(&opt[12], tenant.policy_tag);
    mem::write_be16(&opt[14], tenant.mtu);

    // Option 3: INT Telemetry (class 0x0109, type 0x02, len=2 words = 8B)
    mem::write_be16(&opt[16], OPT_CLASS_INT_TELEM);
    opt[18] = 0x02;
    opt[19] = 0x02;
    mem::write_be32(&opt[20], hop_id);
    mem::write_be32(&opt[24], 0x00010000 | (inner_len & 0xFFFF));

    mem::memcpy(&out[off + tunnel_hdr_len], inner_eth, inner_len);
    return off + tunnel_hdr_len + inner_len;
}

fn int translate_geneve_packet(
    vni_table::VniTable* tbl,
    char* pkt,
    uint pkt_len,
    uint transit_hop_id,
    bool to_vxlan,
    char* out_pkt,
    uint* out_len
) {
    if (pkt_len < 36) return ERR_TRUNCATED;
    // Skip 20B IPv4 + 8B UDP outer headers
    char* gptr = &pkt[28];
    uint glen = pkt_len - 28;

    GeneveHeader gh;
    int rc = parse_geneve(gptr, glen, &gh);
    if (rc != ERR_OK) return rc;

    vni_table::VniTenant* tenant = vni_table::table_lookup(tbl, gh.vni);
    if (tenant == null) return ERR_UNKNOWN_VNI;

    ushort extracted_sgt = tenant.policy_tag;
    uint seen_telemetry = 0;

    GeneveOptIter it = { &gptr[8], (uint)gh.opt_len_bytes };
    GeneveOption opt;
    int opt_err = ERR_OK;
    while (opt_iter_next(&it, &opt, &opt_err)) {
        if (opt.is_critical && !is_known_opt_class(opt.opt_class)) {
            return ERR_UNKNOWN_CRITICAL_OPT;
        }
        if (opt.opt_class == OPT_CLASS_SGT && opt.data_len_bytes >= 4) {
            extracted_sgt = mem::read_be16(opt.data);
        } else if (opt.opt_class == OPT_CLASS_INT_TELEM && opt.data_len_bytes >= 4) {
            seen_telemetry ^= mem::read_be32(opt.data);
        }
    }
    if (opt_err != ERR_OK) return opt_err;

    char* inner_eth = &gptr[8 + (uint)gh.opt_len_bytes];
    uint inner_len = glen - (8 + (uint)gh.opt_len_bytes);

    if (to_vxlan) {
        vni_table::VniTenant tmp = *tenant;
        tmp.policy_tag = extracted_sgt;
        *out_len = encap_vxlan(&tmp, inner_eth, inner_len, true, out_pkt);
    } else {
        *out_len = encap_geneve(tenant, inner_eth, inner_len, transit_hop_id ^ seen_telemetry, true, out_pkt);
    }
    return ERR_OK;
}

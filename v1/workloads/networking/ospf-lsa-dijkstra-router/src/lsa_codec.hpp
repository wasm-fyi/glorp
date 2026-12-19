#ifndef OSPF_LSA_CODEC_HPP
#define OSPF_LSA_CODEC_HPP

#include "ospf_types.hpp"

namespace ospf {

/* RFC 2328 / RFC 905 Fletcher-16 LSA Checksum */
uint16_t compute_lsa_fletcher16(uint8_t *lsa_bytes, uint16_t len);
bool verify_lsa_fletcher16(const uint8_t *lsa_bytes, uint16_t len);

/* RFC 1071 16-bit one's complement IP/OSPF packet checksum */
uint16_t compute_ospf_pkt_checksum(const uint8_t *pkt, uint16_t len);

/* Encode / decode individual LSA */
uint16_t encode_lsa(uint8_t *buf, uint16_t cap, const ParsedLsa &lsa);
bool decode_lsa(const uint8_t *buf, uint16_t avail, uint32_t area_id, ParsedLsa &out, uint16_t &consumed);

/* Encode / decode OSPF Link State Update (LSU) packet */
uint16_t encode_lsu_packet(uint8_t *buf, uint16_t cap, uint32_t src_router_id, uint32_t area_id,
                           const ParsedLsa *lsas, uint32_t count);
bool decode_lsu_packet(const uint8_t *buf, uint16_t len, OspfHeader &hdr, Vec<ParsedLsa> &out_lsas);

} /* namespace ospf */

#endif /* OSPF_LSA_CODEC_HPP */

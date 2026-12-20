#pragma once
#include <stddef.h>
#include <stdint.h>

#define RSS_KEY_LEN 40
#define RSS_RETA_SIZE 128
#define RSS_NUM_QUEUES 16

typedef struct {
    uint32_t lut[36][256];
    uint8_t  reta[RSS_RETA_SIZE];
    uint32_t rx_counts[RSS_NUM_QUEUES];
    uint64_t rx_bytes[RSS_NUM_QUEUES];
    uint64_t rx_hash_xor[RSS_NUM_QUEUES];
} RssEngine;

typedef struct {
    uint32_t tuple_len; // 12 (IPv4 5-tuple) or 36 (IPv6 5-tuple)
    uint32_t l4_len;
    uint16_t ethertype;
    uint16_t vlan_id;
    uint8_t  tuple[36];
} FlowTuple;

void rss_init(RssEngine *eng, const uint8_t key[RSS_KEY_LEN]);
uint32_t rss_toeplitz_scalar(const RssEngine *eng, const uint8_t *tuple, uint32_t len);
void rss_toeplitz_simd4(const RssEngine *eng, const FlowTuple tuples[4], uint32_t out_hashes[4]);
int parse_l2_l4_tuple(const uint8_t *pkt, size_t pkt_len, FlowTuple *out);

#pragma once
#include "gap_recovery.hpp"
#include <stdint.h>

namespace b3 {

constexpr uint64_t B3_SECURITY_IDS[NUM_INSTRUMENTS] = {
    200000101ULL, // PETR4
    200000102ULL, // VALE3
    200000103ULL, // ITUB4
    200000104ULL, // BBDC4
    200000105ULL, // B3SA3
    200000106ULL, // WINZ26
    200000107ULL, // WDOZ26
    200000108ULL, // DI1F28
};

void runExchangeFeedSimulation(FeedHandler &handler);

} // namespace b3

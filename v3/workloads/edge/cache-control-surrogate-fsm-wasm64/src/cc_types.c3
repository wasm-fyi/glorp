module cc_types;

// Directive boolean flags
const uint DIR_NO_CACHE         = 1 << 0;
const uint DIR_NO_STORE         = 1 << 1;
const uint DIR_PRIVATE          = 1 << 2;
const uint DIR_PUBLIC           = 1 << 3;
const uint DIR_MUST_REVALIDATE  = 1 << 4;
const uint DIR_PROXY_REVALIDATE = 1 << 5;
const uint DIR_IMMUTABLE        = 1 << 6;
const uint DIR_ONLY_IF_CACHED   = 1 << 7;
const uint DIR_MAX_STALE_ANY    = 1 << 8;
const uint DIR_NO_TRANSFORM     = 1 << 9;

// Presence mask for valued directives
const uint HAS_MAX_AGE          = 1 << 0;
const uint HAS_S_MAXAGE         = 1 << 1;
const uint HAS_SWR              = 1 << 2;
const uint HAS_SIE              = 1 << 3;
const uint HAS_MIN_FRESH        = 1 << 4;
const uint HAS_MAX_STALE        = 1 << 5;
const uint HAS_SURR_MAX_AGE     = 1 << 6;
const uint HAS_SURR_SWR         = 1 << 7;
const uint HAS_SURR_SIE         = 1 << 8;
const uint HAS_SURR_NO_STORE    = 1 << 9;

enum CacheState : uint {
    HIT_FRESH,
    HIT_STALE_REVALIDATE, // serve stale immediately + async background revalidate
    HIT_STALE_IF_ERROR,   // serve stale on 5xx origin error
    REVALIDATE_REQUIRED,  // conditional GET (If-None-Match / If-Modified-Since)
    MISS_EXPIRED,
    BYPASS_NO_STORE,
    PASS_PRIVATE,
    GATEWAY_TIMEOUT_504
}

struct CacheDirectives {
    uint flags;
    uint has_mask;
    uint max_age;
    uint s_maxage;
    uint stale_while_revalidate;
    uint stale_if_error;
    uint min_fresh;
    uint max_stale;
    uint surr_max_age;
    uint surr_swr;
    uint surr_sie;
}

struct OriginMeta {
    ulong date_ts;
    ulong expires_ts;
    ulong last_modified_ts;
    ulong request_time;
    ulong response_time;
    uint age_header;
    uint status_code;
    bool has_auth_header;
    bool has_expires;
    bool has_last_modified;
    bool has_etag;
}

struct AgeCalc {
    ulong apparent_age;
    ulong response_delay;
    ulong corrected_age_value;
    ulong initial_age;
    ulong resident_time;
    ulong current_age;
    ulong freshness_lifetime;
    long staleness; // > 0 means stale by this many seconds
}

struct CacheDecision {
    CacheState state;
    bool cacheable_at_cdn;
    bool async_revalidate;
    ulong cdn_ttl_remaining;
    ulong downstream_max_age;
    AgeCalc age;
}

module fraud_types;

const int NUM_CARDS = 256;
const int NUM_MCCS = 32;
const int RING_CAP = 32;

alias Float4 = float[<4>];
alias Int4 = int[<4>];

struct CardProfile
{
    float mean_amt;
    float std_amt;
    float limit_1m;
    float limit_1h;
    float limit_24h;
    float last_lat;
    float last_lon;
    uint last_ts;
    ushort home_country;
    ushort last_country;
    int ring_head;
    int ring_count;
    uint[RING_CAP] ring_ts;
    float[RING_CAP] ring_amt;
    ushort[RING_CAP] ring_mcc;
    char[RING_CAP] ring_cnp;
}

struct AuthEvent
{
    ushort card_id;
    ushort mcc;
    ushort country;
    char is_cnp;
    char is_night;
    uint ts_sec;
    float amount;
    float lat;
    float lon;
}

struct VelocitySummary
{
    float spend_1m;
    float spend_1h;
    float spend_24h;
    int cnt_1m;
    int cnt_1h;
    int cnt_24h;
    float geo_kmh;
    int same_mcc_1h;
}

struct FraudEngine
{
    CardProfile[NUM_CARDS] cards;
    uint[4] decision_counts;
    ulong rng;
}

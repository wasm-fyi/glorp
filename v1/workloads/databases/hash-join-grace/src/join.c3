module join;
import partition;

const int MAX_HASH_SLOTS = 2048;
const int MAX_PART_TUPLES = 1024;
const uint EMPTY_SLOT = 0xFFFFFFFF;

struct HashSlot
{
	uint key;
	uint head_idx; // index in partition R slice, or EMPTY_SLOT
}

struct JoinResult
{
	ulong match_count;
	ulong sum_prod;
	ulong xor_digest;
	uint max_part_r;
	uint max_part_s;
}

HashSlot[MAX_HASH_SLOTS] g_slots;
uint[MAX_PART_TUPLES] g_next_dup;

fn uint next_pow2(uint v) @inline
{
	uint p = 16;
	while (p < v && p < MAX_HASH_SLOTS)
	{
		p <<= 1;
	}
	return p;
}

fn JoinResult execute_grace_join(
	partition::Tuple* r_part,
	partition::PartitionedRel* r_meta,
	partition::Tuple* s_part,
	partition::PartitionedRel* s_meta
)
{
	JoinResult res;
	res.match_count = 0;
	res.sum_prod = 0;
	res.xor_digest = 0x9E3779B97F4A7C15;
	res.max_part_r = 0;
	res.max_part_s = 0;

	for (int p = 0; p < partition::NUM_PARTITIONS; p++)
	{
		uint r_cnt = r_meta.counts[p];
		uint s_cnt = s_meta.counts[p];
		if (r_cnt > res.max_part_r) res.max_part_r = r_cnt;
		if (s_cnt > res.max_part_s) res.max_part_s = s_cnt;

		if (r_cnt == 0 || s_cnt == 0) continue;
		if (r_cnt > MAX_PART_TUPLES) continue;

		uint r_off = r_meta.offsets[p];
		uint s_off = s_meta.offsets[p];

		// Size probe hash table to <= 50% load factor
		uint cap = next_pow2(r_cnt * 2 + 1);
		uint mask = cap - 1;
		for (uint i = 0; i < cap; i++)
		{
			g_slots[i].head_idx = EMPTY_SLOT;
		}

		// Build phase: insert R_p keys into open-addressing table with duplicate chain
		for (uint i = 0; i < r_cnt; i++)
		{
			uint k = r_part[r_off + i].key;
			uint idx = partition::hash_key_probe(k) & mask;
			while (true)
			{
				if (g_slots[idx].head_idx == EMPTY_SLOT)
				{
					g_slots[idx].key = k;
					g_slots[idx].head_idx = i;
					g_next_dup[i] = EMPTY_SLOT;
					break;
				}
				if (g_slots[idx].key == k)
				{
					g_next_dup[i] = g_slots[idx].head_idx;
					g_slots[idx].head_idx = i;
					break;
				}
				idx = (idx + 1) & mask;
			}
		}

		// Probe phase: stream S_p and emit all matching (r, s) pairs
		for (uint j = 0; j < s_cnt; j++)
		{
			partition::Tuple* st = &s_part[s_off + j];
			uint k = st.key;
			uint idx = partition::hash_key_probe(k) & mask;
			while (g_slots[idx].head_idx != EMPTY_SLOT)
			{
				if (g_slots[idx].key == k)
				{
					uint cur = g_slots[idx].head_idx;
					while (cur != EMPTY_SLOT)
					{
						partition::Tuple* rt = &r_part[r_off + cur];
						long prod = (long)rt.val * (long)st.val;
						res.match_count++;
						res.sum_prod += (ulong)prod;
						ulong pair_mix = ((ulong)rt.row_id << 32) | (ulong)st.row_id;
						pair_mix ^= ((ulong)rt.tag << 16) ^ (ulong)st.tag;
						res.xor_digest ^= pair_mix * 1099511628211;
						cur = g_next_dup[cur];
					}
					break;
				}
				idx = (idx + 1) & mask;
			}
		}
	}

	return res;
}

module main;
import partition;
import join;

partition::Tuple[partition::MAX_R_ROWS] g_r_src;
partition::Tuple[partition::MAX_R_ROWS] g_r_part;
partition::Tuple[partition::MAX_S_ROWS] g_s_src;
partition::Tuple[partition::MAX_S_ROWS] g_s_part;
partition::PartitionedRel g_r_meta;
partition::PartitionedRel g_s_meta;

fn ulong fnv64_u64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn uint xorshift32(uint* s) @inline
{
	uint x = *s;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*s = x;
	return x;
}

fn void gen_pk_fk_relations(uint r_n, uint s_n)
{
	uint rng = 0x51A7F00D;
	// R: unique scrambled dimension keys
	for (uint i = 0; i < r_n; i++)
	{
		uint key = ((i * 2654435761) ^ 0xA5A55A5A) & 0x00FFFFFF;
		g_r_src[i].key = key;
		g_r_src[i].val = (int)((i % 251) - 120);
		g_r_src[i].row_id = i;
		g_r_src[i].tag = (uint)(i & 0xFFFF);
	}
	// S: skewed foreign keys + 15% non-matching keys
	for (uint j = 0; j < s_n; j++)
	{
		uint r = xorshift32(&rng);
		uint key;
		if ((r % 20) < 3)
		{
			// Non-matching key
			key = 0x01000000 | (r & 0x00FFFFFF);
		}
		else
		{
			// Skewed hot keys on lower indices + uniform spread
			uint idx = ((r & 3) == 0) ? (r % 256) : (r % r_n);
			key = ((idx * 2654435761) ^ 0xA5A55A5A) & 0x00FFFFFF;
		}
		g_s_src[j].key = key;
		g_s_src[j].val = (int)((r & 127) - 64);
		g_s_src[j].row_id = j;
		g_s_src[j].tag = (uint)((r >> 8) & 0xFFFF);
	}
}

fn void gen_many_to_many_relations(uint r_n, uint s_n)
{
	uint rng = 0xD15EA5E5;
	for (uint i = 0; i < r_n; i++)
	{
		uint r = xorshift32(&rng);
		uint key = 10000 + (r % 1200);
		g_r_src[i].key = key;
		g_r_src[i].val = (int)((r >> 4) & 255) - 100;
		g_r_src[i].row_id = i;
		g_r_src[i].tag = (uint)(i & 0xFFFF);
	}
	for (uint j = 0; j < s_n; j++)
	{
		uint r = xorshift32(&rng);
		uint key = 10000 + (r % 1400);
		g_s_src[j].key = key;
		g_s_src[j].val = (int)((r >> 6) & 255) - 128;
		g_s_src[j].row_id = j;
		g_s_src[j].tag = (uint)(j & 0xFFFF);
	}
}

fn ulong run_grace_join(uint r_n, uint s_n, ulong h0)
{
	partition::radix_partition(&g_r_src[0], r_n, &g_r_part[0], &g_r_meta);
	partition::radix_partition(&g_s_src[0], s_n, &g_s_part[0], &g_s_meta);

	// Verify partition conservation and partition invariant
	uint sum_r = 0;
	uint sum_s = 0;
	for (int p = 0; p < partition::NUM_PARTITIONS; p++)
	{
		sum_r += g_r_meta.counts[p];
		sum_s += g_s_meta.counts[p];
		uint r_off = g_r_meta.offsets[p];
		for (uint i = 0; i < g_r_meta.counts[p]; i++)
		{
			if (partition::hash_key_partition(g_r_part[r_off + i].key) != (uint)p)
			{
				return 0xDEAD000000000001;
			}
		}
	}
	if (sum_r != r_n || sum_s != s_n) return 0xDEAD000000000002;

	join::JoinResult res = join::execute_grace_join(&g_r_part[0], &g_r_meta, &g_s_part[0], &g_s_meta);

	ulong h = h0;
	h = fnv64_u64(h, res.match_count);
	h = fnv64_u64(h, res.sum_prod);
	h = fnv64_u64(h, res.xor_digest);
	h = fnv64_u64(h, (ulong)res.max_part_r);
	h = fnv64_u64(h, (ulong)res.max_part_s);
	return h;
}

fn ulong benchmark() @export("benchmark")
{
	ulong h = 14695981039346656037;

	gen_pk_fk_relations(4096, 16384);
	h = run_grace_join(4096, 16384, h);

	gen_many_to_many_relations(4096, 8192);
	h = run_grace_join(4096, 8192, h);

	return h;
}

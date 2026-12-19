// 1. Recursive CTE + Window Functions + Named WINDOW + FILTER + JSONB
let sql_cte_window : String =
  #|WITH RECURSIVE org_tree (id, parent_id, depth, path) AS MATERIALIZED (
  #|  SELECT d.id, d.parent_id, 0, ARRAY[d.id]
  #|  FROM departments d
  #|  WHERE d.parent_id IS NULL AND d.meta @> '{"active": true}'::jsonb
  #|  UNION ALL
  #|  SELECT c.id, c.parent_id, t.depth + 1, t.path || c.id
  #|  FROM departments c
  #|  INNER JOIN org_tree t ON c.parent_id = t.id
  #|  WHERE NOT (c.id = ANY(t.path)) AND t.depth < 12
  #|),
  #|dept_metrics AS NOT MATERIALIZED (
  #|  SELECT
  #|    e.dept_id,
  #|    e.region,
  #|    COUNT(*) FILTER (WHERE e.status = 'active') AS active_headcount,
  #|    SUM((e.comp_json->>'base_salary')::numeric(12, 2)) AS total_base,
  #|    AVG((e.comp_json#>'{equity,grant_usd}')::numeric) OVER w_region AS region_avg_eq,
  #|    DENSE_RANK() OVER (
  #|      PARTITION BY e.region
  #|      ORDER BY (e.comp_json->>'base_salary')::numeric DESC NULLS LAST
  #|      ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW EXCLUDE TIES
  #|    ) AS comp_rank
  #|  FROM employees e
  #|  WHERE e.comp_json ? 'base_salary'
  #|    AND e.email ILIKE '%@corp.example.com'
  #|    AND e.hire_year BETWEEN 2018 AND 2026
  #|  GROUP BY e.dept_id, e.region, e.comp_json
  #|  HAVING COUNT(*) >= 3
  #|  WINDOW w_region AS (
  #|    PARTITION BY e.region
  #|    ORDER BY e.dept_id ASC
  #|    RANGE BETWEEN 2 PRECEDING AND 2 FOLLOWING EXCLUDE CURRENT ROW
  #|  )
  #|)
  #|SELECT DISTINCT ON (ot.id)
  #|  ot.id,
  #|  ot.depth,
  #|  dm.active_headcount,
  #|  dm.total_base,
  #|  dm.region_avg_eq,
  #|  dm.comp_rank,
  #|  COALESCE(dm.total_base / NULLIF(dm.active_headcount, 0), 0.0) AS avg_base
  #|FROM org_tree ot
  #|LEFT OUTER JOIN dept_metrics dm USING (dept_id)
  #|ORDER BY ot.id ASC, dm.comp_rank ASC NULLS LAST
  #|LIMIT 250 OFFSET 10
  #|FOR UPDATE SKIP LOCKED;

// 2. LATERAL subquery + LATERAL JSONB table function WITH ORDINALITY + nested comments
let sql_lateral_jsonb : String =
  #|/* Multi-tenant event analytics /* with nested PG block comment */ */
  #|SELECT
  #|  t.tenant_id,
  #|  t.plan_tier,
  #|  ev.event_ts,
  #|  elem.val->>'action' AS action_name,
  #|  (elem.val#>>'{metrics,latency_ms}')::double precision AS latency_ms,
  #|  elem.ord AS item_pos,
  #|  PERCENTILE_CONT(0.95) OVER (
  #|    PARTITION BY t.tenant_id
  #|    ORDER BY ev.event_ts DESC
  #|    GROUPS BETWEEN 1 PRECEDING AND 1 FOLLOWING EXCLUDE GROUP
  #|  ) AS p95_window,
  #|  CASE
  #|    WHEN elem.val ?| ARRAY['error', 'timeout'] THEN 'degraded'
  #|    WHEN elem.val ?& ARRAY['trace_id', 'span_id'] THEN 'traced'
  #|    ELSE 'normal'
  #|  END AS health_state
  #|FROM tenants t
  #|INNER JOIN LATERAL (
  #|  SELECT e.event_ts, e.payload_jsonb
  #|  FROM audit_events e
  #|  WHERE e.tenant_id = t.tenant_id
  #|    AND e.payload_jsonb->'env'->>'region' ~ '^(us|eu)-[a-z]+-[0-9]$'
  #|  ORDER BY e.event_ts DESC
  #|  FETCH FIRST 50 ROWS ONLY
  #|) AS ev ON TRUE
  #|CROSS JOIN LATERAL jsonb_array_elements(ev.payload_jsonb->'items') WITH ORDINALITY AS elem(val, ord)
  #|WHERE EXISTS (
  #|  SELECT 1 FROM feature_flags ff
  #|  WHERE ff.tenant_id = t.tenant_id AND ff.flags @> '{"analytics_v3": true}'::jsonb
  #|)
  #|ORDER BY t.tenant_id, latency_ms DESC NULLS LAST;

// 3. DDL: Partitioned CREATE TABLE with GENERATED ALWAYS AS STORED + partial GIN INDEX + ALTER TABLE
let sql_ddl_suite : String =
  #|CREATE TABLE IF NOT EXISTS billing_ledger (
  #|  ledger_id BIGINT NOT NULL,
  #|  account_id UUID NOT NULL REFERENCES accounts(id),
  #|  posted_at TIMESTAMP WITH TIME ZONE NOT NULL DEFAULT now(),
  #|  gross_cents BIGINT NOT NULL CHECK (gross_cents >= 0),
  #|  tax_cents BIGINT NOT NULL DEFAULT 0,
  #|  net_cents BIGINT GENERATED ALWAYS AS (gross_cents - tax_cents) STORED,
  #|  currency VARCHAR(3) NOT NULL DEFAULT 'USD',
  #|  tags TEXT[] NOT NULL DEFAULT ARRAY['standard'],
  #|  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  #|  CONSTRAINT pk_billing_ledger PRIMARY KEY (ledger_id, posted_at),
  #|  CONSTRAINT chk_currency CHECK (currency IN ('USD', 'EUR', 'GBP', 'JPY'))
  #|) PARTITION BY RANGE (posted_at);
  #|
  #|CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_ledger_meta_gin
  #|  ON billing_ledger USING gin ((metadata->'invoice'), tags)
  #|  INCLUDE (currency, net_cents)
  #|  WHERE net_cents > 0 AND metadata ? 'invoice';
  #|
  #|ALTER TABLE billing_ledger
  #|  ADD COLUMN reconciliation_state VARCHAR(24) NOT NULL DEFAULT 'pending',
  #|  ALTER COLUMN currency SET DEFAULT 'EUR',
  #|  ADD CONSTRAINT chk_net_positive CHECK (net_cents >= 0),
  #|  RENAME COLUMN tags TO label_tags,
  #|  DROP COLUMN legacy_code;

// 4. DML: CTE + INSERT ON CONFLICT DO UPDATE RETURNING + UPDATE FROM RETURNING + DELETE USING RETURNING
let sql_dml_returning : String =
  #|WITH staged_orders AS (
  #|  SELECT
  #|    $1::bigint AS order_id,
  #|    $2::uuid AS customer_id,
  #|    CAST($3 AS numeric(12, 2)) AS total_amt,
  #|    EXTRACT(EPOCH FROM created_at) AS epoch_sec,
  #|    $$dollar-quoted payload with 'quotes' and -> arrows$$ AS raw_note
  #|  FROM raw_order_feed
  #|  WHERE raw_note !~ '^TEST_' AND payload->'flags'->>'valid' = 'true'
  #|)
  #|INSERT INTO orders (order_id, customer_id, total_amt, note, updated_at)
  #|SELECT order_id, customer_id, total_amt, raw_note, now()
  #|FROM staged_orders
  #|ON CONFLICT (order_id) DO UPDATE SET
  #|  total_amt = EXCLUDED.total_amt + orders.total_amt,
  #|  note = COALESCE(EXCLUDED.note, orders.note),
  #|  updated_at = now()
  #|WHERE orders.locked IS NOT TRUE
  #|RETURNING order_id, total_amt, (total_amt * 1.08)::numeric(12, 2) AS with_tax;
  #|
  #|UPDATE inventory_slots AS s
  #|SET
  #|  reserved_qty = s.reserved_qty + d.delta_qty,
  #|  attrs = s.attrs || d.patch_jsonb
  #|FROM pending_deltas d
  #|WHERE s.sku = d.sku AND s.warehouse_id = d.warehouse_id AND s.attrs <@ d.allowed_mask
  #|RETURNING s.sku, s.reserved_qty, s.attrs->>'bin' AS bin_code;
  #|
  #|DELETE FROM expired_sessions es
  #|USING revoked_tokens rt
  #|WHERE es.token_hash = rt.token_hash
  #|  AND (es.expires_at < $1 OR es.claims->'scope'->>0 = 'guest')
  #|RETURNING es.session_id, es.user_id;

// 5. Intentional syntax/window-frame/clause errors interleaved with valid statements for typed exception recovery
let sql_error_recovery : String =
  #|SELECT a, b FROM good_before WHERE x > 1;
  #|SELECT SUM(x) OVER (PARTITION BY y ROWS BETWEEN UNBOUNDED INVALID_BOUND AND CURRENT ROW) FROM bad_window;
  #|SELECT (1 + ) FROM bad_expr;
  #|INSERT bad_missing_into VALUES (1, 2);
  #|SELECT @illegal_op FROM bad_lex;
  #|SELECT id, ROW_NUMBER() OVER (PARTITION BY grp ORDER BY score DESC) AS rn,
  #|       payload->'nested'->>'k' AS val
  #|FROM recovered_after_errors
  #|WHERE status NOT IN ('deleted', 'archived') AND score BETWEEN 10 AND 999
  #|ORDER BY rn ASC LIMIT 20;

let pg_corpus : Array[String] = [
  sql_cte_window,
  sql_lateral_jsonb,
  sql_ddl_suite,
  sql_dml_returning,
  sql_error_recovery,
]

pub fn benchmark() -> Int64 {
  let mut acc : Int64 = -3750763034362895579L
  let prime : Int64 = 1099511628211L
  let mut round = 0
  while round < 18 {
    let mut i = 0
    while i < pg_corpus.length() {
      let (outcomes, tok_cnt) = parse_script(pg_corpus[i])
      let (h, parsed_cnt, err_cnt) = analyze_and_hash(outcomes, tok_cnt)
      // Strict self-check: scripts 0..3 must parse with 0 errors; script 4 must parse 2 valid & recover >= 4 errors!
      if i < 4 {
        if err_cnt != 0 || parsed_cnt == 0 {
          abort("unexpected parse error in valid PostgreSQL script")
        }
      } else if parsed_cnt < 2 || err_cnt < 4 {
        abort("error recovery did not catch expected syntax/lex errors")
      }
      acc = (acc ^ h ^ (round.to_int64() * 131L + i.to_int64())) * prime
      i = i + 1
    }
    round = round + 1
  }
  acc
}

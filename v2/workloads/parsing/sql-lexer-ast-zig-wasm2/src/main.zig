const parser_mod = @import("parser.zig");
const Parser = parser_mod.Parser;
const NONE = parser_mod.NONE;

const SQL_CORPUS =
    \\-- Query 1: Multi-CTE revenue attribution with joins, aggregates, HAVING, and ORDER BY
    \\WITH active_accounts AS (
    \\    SELECT a.account_id, a.org_name, a.tier, a.region
    \\    FROM accounts AS a
    \\    WHERE a.status = 'active' AND a.created_epoch >= 1700000000 AND a.deleted_at IS NULL
    \\),
    \\regional_orders AS (
    \\    SELECT o.account_id, o.currency, SUM(o.subtotal_cents - o.discount_cents) AS net_cents,
    \\           COUNT(DISTINCT o.order_id) AS order_count
    \\    FROM orders o
    \\    INNER JOIN order_items oi ON oi.order_id = o.order_id AND oi.quantity > 0
    \\    WHERE o.state NOT IN ('cancelled', 'fraud', 'refunded')
    \\      AND o.total_cents BETWEEN 500 AND 9500000
    \\    GROUP BY o.account_id, o.currency
    \\    HAVING SUM(o.subtotal_cents) > 10000 AND COUNT(*) >= 2
    \\)
    \\SELECT aa.region, aa.tier, COUNT(aa.account_id) AS accounts,
    \\       SUM(ro.net_cents) AS revenue_cents,
    \\       CASE
    \\           WHEN SUM(ro.net_cents) >= 500000 THEN 'platinum'
    \\           WHEN SUM(ro.net_cents) >= 100000 THEN 'gold'
    \\           ELSE 'standard'
    \\       END AS segment
    \\FROM active_accounts aa
    \\LEFT OUTER JOIN regional_orders ro ON ro.account_id = aa.account_id
    \\WHERE aa.org_name NOT LIKE '%test%'
    \\GROUP BY aa.region, aa.tier
    \\HAVING COUNT(aa.account_id) > 1
    \\ORDER BY revenue_cents DESC, aa.region ASC
    \\LIMIT 50 OFFSET 10;
    \\
    \\/* Query 2: Recursive CTE dependency graph traversal with UNION ALL */
    \\WITH RECURSIVE dep_tree(pkg_id, root_id, depth, weight) AS (
    \\    SELECT p.id, p.id, 0, CAST(p.size_kb AS INT)
    \\    FROM packages p
    \\    WHERE p.is_root = TRUE
    \\    UNION ALL
    \\    SELECT e.target_id, dt.root_id, dt.depth + 1, dt.weight + e.cost * 2
    \\    FROM dep_tree dt
    \\    INNER JOIN package_edges e ON e.source_id = dt.pkg_id
    \\    WHERE dt.depth < 12 AND e.optional = FALSE
    \\)
    \\SELECT dt.root_id, MAX(dt.depth) AS max_depth, SUM(dt.weight) AS total_weight
    \\FROM dep_tree dt
    \\GROUP BY dt.root_id
    \\ORDER BY total_weight DESC
    \\LIMIT 25;
    \\
    \\-- Query 3: Complex Pratt operator precedence, arithmetic, scalar subquery & EXISTS
    \\SELECT u.id, u.handle || '@' || u.domain AS full_addr,
    \\       (s.score * 100 + s.bonus * (3 + 4 * 2) - s.penalty / 2) % 997 AS weighted_rank,
    \\       (SELECT AVG(m.latency_ms) FROM metrics m WHERE m.user_id = u.id AND m.ok = TRUE) AS avg_lat
    \\FROM "users" u
    \\INNER JOIN scores s ON s.user_id = u.id
    \\RIGHT JOIN cohorts c ON c.id = u.cohort_id
    \\CROSS JOIN global_config cfg
    \\WHERE (u.flags = 1 OR u.flags = 3)
    \\  AND NOT (s.score < 10 AND s.bonus <= 0)
    \\  AND EXISTS (SELECT 1 FROM sessions ses WHERE ses.user_id = u.id AND ses.duration_s >= 30)
    \\  AND u.country IN ('US', 'DE', 'JP', 'GB', 'CA')
    \\ORDER BY weighted_rank DESC, u.id ASC;
    \\
    \\-- Query 4: Subquery in FROM + FULL OUTER JOIN + CASE with base expression + CAST
    \\SELECT summary.bucket, summary.hits,
    \\       CASE summary.bucket
    \\           WHEN 1 THEN 10 + 20 * 3
    \\           WHEN 2 THEN (10 + 20) * 3
    \\           WHEN 3 THEN 100 - 45 / 5
    \\           ELSE -1
    \\       END AS bucket_weight,
    \\       CAST(summary.hits * 1000 / (summary.total + 1) AS BIGINT) AS rate_ppm
    \\FROM (
    \\    SELECT e.bucket, COUNT(*) AS hits, SUM(e.bytes) AS total
    \\    FROM telemetry_events e
    \\    WHERE e.code != 500 AND e.code <> 502 AND e.msg LIKE 'ok:%'
    \\    GROUP BY e.bucket
    \\) AS summary
    \\FULL OUTER JOIN quotas q ON q.bucket = summary.bucket
    \\WHERE summary.hits IS NOT NULL AND q.cap >= summary.hits
    \\GROUP BY summary.bucket, summary.hits, summary.total
    \\HAVING SUM(q.cap - summary.hits) >= 0
    \\ORDER BY bucket_weight DESC, rate_ppm DESC
    \\LIMIT 100;
    \\
    \\-- Query 5: Correlated IN subquery + DISTINCT + escaped quotes
    \\SELECT DISTINCT p.sku, p.title, p.price_cents * (100 - p.discount_pct) / 100 AS net_price
    \\FROM catalog.products p
    \\WHERE p.category_id IN (
    \\    SELECT c.id FROM catalog.categories c WHERE c.label = 'O''Reilly Classics' AND c.active = TRUE
    \\)
    \\  AND p.stock_qty NOT BETWEEN 0 AND 4
    \\ORDER BY net_price ASC, p.sku ASC
    \\LIMIT 20 OFFSET 0;
;

var g_parser: Parser = undefined;

export fn benchmark() u64 {
    var total_hash: u64 = 0xcbf29ce484222325;
    var total_nodes: u64 = 0;
    var total_stmts: u64 = 0;

    // Parse & evaluate the entire multi-statement SQL corpus across 8 iterations
    // with distinct deterministic row seeds so lexer, Pratt parser, and AST evaluator
    // are all exercised thoroughly.
    var iter: u64 = 0;
    while (iter < 8) : (iter += 1) {
        g_parser.reset(SQL_CORPUS);

        var stmt_idx: u64 = 0;
        while (g_parser.cur.kind != .eof) {
            const stmt_id = g_parser.parseSelectStatement();
            if (stmt_id == NONE) {
                return 0xDEAD_5010_0000_0001;
            }
            if (g_parser.cur.kind == .semicolon) {
                _ = g_parser.advance();
            }

            // Evaluate each parsed AST against 3 deterministic row environments
            var r: u64 = 0;
            while (r < 3) : (r += 1) {
                const seed = (iter *% 0x9e3779b97f4a7c15) ^ (stmt_idx *% 0x517cc1b727220a95) ^ (r *% 0x94d049bb133111eb);
                _ = g_parser.evalStmt(stmt_id, seed, &total_hash);
            }
            stmt_idx += 1;
        }

        if (g_parser.err_count != 0) {
            return 0xDEAD_5010_0000_0000 | @as(u64, g_parser.err_count);
        }

        total_nodes += g_parser.node_count;
        total_stmts += g_parser.stmt_count;
    }

    return total_hash ^ (total_nodes << 24) ^ (total_stmts << 8);
}

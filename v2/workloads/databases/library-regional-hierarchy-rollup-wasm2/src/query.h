static const char reporting_query[] =
"WITH RECURSIVE lineage(branch, ancestor, depth) AS ( "
"SELECT id, id, 0 FROM branch "
"UNION ALL "
"SELECT lineage.branch, branch.parent, depth + 1 "
"FROM lineage JOIN branch ON branch.id = lineage.ancestor WHERE branch.parent >= 0 "
") "
"SELECT lineage.ancestor, lineage.depth, event.day / 7, COUNT(*), "
"SUM(event.minutes), SUM(event.renewed) "
"FROM event JOIN lineage ON event.branch = lineage.branch "
"GROUP BY lineage.ancestor, lineage.depth, event.day / 7 "
"ORDER BY lineage.ancestor, lineage.depth, event.day / 7 ";

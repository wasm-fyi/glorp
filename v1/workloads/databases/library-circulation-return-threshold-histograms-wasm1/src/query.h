static const char reporting_query[] =
"SELECT day/13 AS period, medium, minutes/63 AS bucket, "
"COUNT(*), SUM(CASE WHEN renewed=1 THEN minutes ELSE 0 END), "
"SUM(CASE WHEN minutes>=180 THEN 1 ELSE 0 END) "
"FROM event GROUP BY period, medium, bucket ORDER BY period, medium, bucket ";

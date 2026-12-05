-- psl_indexing.sql to Measure what the indexes do
-- Plans, execution times and costs for the Indexing Report







-- Step 1: record the starting state.
SELECT indexname,
       pg_size_pretty(pg_relation_size(('psl_dw.' || indexname)::regclass)) AS index_size
FROM pg_indexes
WHERE schemaname = 'psl_dw' AND tablename = 'fact_delivery'
ORDER BY indexname;

SELECT pg_size_pretty(pg_relation_size('psl_dw.fact_delivery'))       AS table_size,
       pg_size_pretty(pg_total_relation_size('psl_dw.fact_delivery')) AS table_with_indexes;

SELECT player_key, player_name FROM psl_dw.dim_player WHERE player_name = 'Hasan Ali';

SELECT team_key, team_name FROM psl_dw.dim_team WHERE team_name = 'Lahore Qalandars';

-- Output of the above
-- "fact_delivery_pkey"    "1880 kB"
-- "idx_fd_batter"    "792 kB"
-- "idx_fd_batting_team"    "576 kB"
-- "idx_fd_bowler"    "816 kB"
-- "idx_fd_bowling_team"    "568 kB"
-- "idx_fd_date"    "976 kB"
-- "idx_fd_over"    "632 kB"
-- "idx_fd_venue"    "568 kB"

-- "7624 kB"    "14 MB"

-- 152    "Hasan Ali"

-- 4    "Lahore Qalandars"

-- The first query lists the 8 indexes on fact_delivery (the primary key and the 7 we made) with their sizes. Storage is one of the costs the Indexing Report must name.
-- The second compares the size of the table alone with the table plus all its indexes, which shows how much space the indexes take.
-- The last two find the surrogate keys to put in the test queries: Hasan Ali (the bowler) and Lahore Qalandars (the team). 
-- Surrogate keys are different numbers in every database

-- The table itself is 7.6 MB. The table plus all its indexes is 14 MB, so about 6.6 MB of the total is indexes.
-- Each of the 7 extra indexes we built is 570 kB to 980 kB. Together they are about 4.8 MB, so they add roughly 63% on top of the table's size. 
-- The primary key index (1.9 MB) is the largest single index.
-- This is one of the costs the Indexing Report must name: storage. Every index also has to be updated whenever rows are loaded, which slows loads down. 
-- Indexes are only worth keeping if they make queries faster by enough to justify that.








-- Step 2: clean baseline and experiment 1 "before"
DROP INDEX IF EXISTS psl_dw.idx_fd_batter;
DROP INDEX IF EXISTS psl_dw.idx_fd_bowler;
DROP INDEX IF EXISTS psl_dw.idx_fd_batting_team;
DROP INDEX IF EXISTS psl_dw.idx_fd_bowling_team;
DROP INDEX IF EXISTS psl_dw.idx_fd_date;
DROP INDEX IF EXISTS psl_dw.idx_fd_venue;
DROP INDEX IF EXISTS psl_dw.idx_fd_over;

ANALYZE psl_dw.fact_delivery;

EXPLAIN (ANALYZE, BUFFERS)
SELECT match_key, innings_key, delivery_seq, runs_batter, runs_conceded, is_legal_ball
FROM psl_dw.fact_delivery
WHERE bowler_key = 152;









-- Step 3: experiment 1 "after".


CREATE INDEX idx_fd_bowler ON psl_dw.fact_delivery USING btree (bowler_key);

ANALYZE psl_dw.fact_delivery;

EXPLAIN (ANALYZE, BUFFERS)
SELECT match_key, innings_key, delivery_seq, runs_batter, runs_conceded, is_legal_ball
FROM psl_dw.fact_delivery
WHERE bowler_key = 152;

-- 							Before		After
-- Scan type				Seq Scan	Bitmap Index Scan + Bitmap Heap Scan
-- Execution time			9.495 ms	0.865 ms (about 11 times faster)
-- Planner cost				2000.49		1011.50 (about half)
-- Pages read (buffers)		953			215 (211 + 4)
-- Rows returned			2,357		2,357 (the result did not change)














-- Step 4: experiment 2 "before". 
-- There is no index on the team or the date right now, so this is the baseline.
EXPLAIN (ANALYZE, BUFFERS)
SELECT match_key, innings_key, delivery_seq, runs_total, is_legal_ball, wicket_count
FROM psl_dw.fact_delivery
WHERE batting_team_key = 4
  AND date_key BETWEEN 20260401 AND 20260430;



-- Step 5: experiment 2 "after".
CREATE INDEX idx_fd_team_date ON psl_dw.fact_delivery (batting_team_key, date_key);

ANALYZE psl_dw.fact_delivery;

EXPLAIN (ANALYZE, BUFFERS)
SELECT match_key, innings_key, delivery_seq, runs_total, is_legal_ball, wicket_count
FROM psl_dw.fact_delivery
WHERE batting_team_key = 4
  AND date_key BETWEEN 20260401 AND 20260430;



-- it is the clearest win so far.

-- 						Before			After
-- Scan type			Seq Scan		Bitmap Index Scan + Bitmap Heap Scan
-- Execution time		13.938 ms		0.608 ms (about 23 times faster)
-- Planner cost			2419.48			1051.08 (about 57% lower)
-- Pages read (buffers)	953				22 (19 + 3)
-- Rows returned		932				932 (the result did not change)





-- Step 6: experiment 3 "before". This test is about a covering index.
-- The "before" is the plain bowler index that we created in experiment 1, and the "after" will replace it with one that also stores the columns the query needs


VACUUM (ANALYZE) psl_dw.fact_delivery;


EXPLAIN (ANALYZE, BUFFERS)
SELECT SUM(is_legal_ball)  AS balls,
       SUM(runs_conceded)  AS runs,
       SUM(wicket_count)   AS wickets
FROM psl_dw.fact_delivery
WHERE bowler_key = 152;





-- Step 7: experiment 3 "after".
DROP INDEX psl_dw.idx_fd_bowler;

CREATE INDEX idx_fd_bowler_covering
ON psl_dw.fact_delivery (bowler_key)
INCLUDE (is_legal_ball, runs_conceded, wicket_count);




VACUUM (ANALYZE) psl_dw.fact_delivery;



EXPLAIN (ANALYZE, BUFFERS)
SELECT SUM(is_legal_ball)  AS balls,
       SUM(runs_conceded)  AS runs,
       SUM(wicket_count)   AS wickets
FROM psl_dw.fact_delivery
WHERE bowler_key = 152;



-- 						Before (plain bowler index)				After (covering index)
-- Scan type			Bitmap Index Scan + Bitmap Heap Scan	Index Only Scan, Heap Fetches: 0
-- Execution time		1.780 ms								0.584 ms (about 3 times faster)
-- Planner cost			1031.49									98.68 (about 90% lower)
-- Pages read (buffers)	215										13 (about 94% fewer)
-- Result				the same three totals					the same three totals









-- Step 8: record the index sizes
SELECT indexname,
       pg_size_pretty(pg_relation_size(('psl_dw.' || indexname)::regclass)) AS index_size
FROM pg_indexes
WHERE schemaname = 'psl_dw'
  AND tablename = 'fact_delivery'
  AND indexname IN ('idx_fd_team_date', 'idx_fd_bowler_covering')
ORDER BY indexname;

-- "idx_fd_bowler_covering"	"2608 kB"
-- "idx_fd_team_date"	"608 kB"












-- Step 9: restore the original indexes.

DROP INDEX IF EXISTS psl_dw.idx_fd_bowler_covering;

CREATE INDEX IF NOT EXISTS idx_fd_batter       ON psl_dw.fact_delivery (batter_key);
CREATE INDEX IF NOT EXISTS idx_fd_bowler       ON psl_dw.fact_delivery (bowler_key);
CREATE INDEX IF NOT EXISTS idx_fd_batting_team ON psl_dw.fact_delivery (batting_team_key);
CREATE INDEX IF NOT EXISTS idx_fd_bowling_team ON psl_dw.fact_delivery (bowling_team_key);
CREATE INDEX IF NOT EXISTS idx_fd_date         ON psl_dw.fact_delivery (date_key);
CREATE INDEX IF NOT EXISTS idx_fd_venue        ON psl_dw.fact_delivery (venue_key);
CREATE INDEX IF NOT EXISTS idx_fd_over         ON psl_dw.fact_delivery (over_key);

ANALYZE psl_dw.fact_delivery;

SELECT indexname FROM pg_indexes
WHERE schemaname = 'psl_dw' AND tablename = 'fact_delivery'
ORDER BY indexname;







/*
SUMMARY: psl_indexing.sql

Query optimization on psl_dw.fact_delivery (83,799 rows, table 7,624 kB, 14 MB
with indexes). The 7 secondary indexes from psl_indexes.sql were dropped to get
a clean baseline, then each experiment was measured with EXPLAIN (ANALYZE,
BUFFERS) before and after. Baselines are third runs; the "after" runs of
experiments 1 and 2 are single runs. Execution time varies a little between
runs, so plan shape, cost and pages read are the stable measures.

1. Single-column B-tree on bowler_key  (all deliveries of one bowler, 2,357 rows)
   Seq Scan, cost 2000.49, 953 pages, 9.495 ms
   -> Bitmap Index Scan + Bitmap Heap Scan, cost 1011.50, 215 pages, 0.865 ms
2. Composite B-tree on (batting_team_key, date_key)  (one team, one month, 932 rows)
   Seq Scan, cost 2419.48, 953 pages, 13.938 ms
   -> Bitmap Index Scan + Bitmap Heap Scan, cost 1051.08, 22 pages, 0.608 ms
3. Covering B-tree on bowler_key INCLUDE (is_legal_ball, runs_conceded,
   wicket_count)  (one bowler's totals)
   Plain index: Bitmap scan, cost 1031.49, 215 pages, 1.780 ms
   -> Index Only Scan with 0 heap fetches, cost 98.68, 13 pages, 0.584 ms

Index sizes: plain bowler 816 kB, composite team and date 608 kB (less than the
two single-column indexes together, 1,552 kB), covering 2,608 kB. The 7
secondary indexes together are about 4.8 MB, 63% of the table size.

Costs: storage, slower loads, and for the covering index a dependence on an
up-to-date visibility map (VACUUM). Results returned were identical before and
after in every experiment.

Recommended index: idx_fd_team_date. It cut the pages read from 953 to 22 and is
smaller than the two single-column indexes it overlaps with.

Final state: the 7 original indexes restored, plus idx_fd_team_date.
*/



















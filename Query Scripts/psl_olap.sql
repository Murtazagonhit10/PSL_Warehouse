
-- OLAP SQL File

-- ROLLUP (team, phase, innings) makes one query produce four levels of rows:
-- Detail: runs for one team, in one phase, in one innings.
-- Team and phase subtotal: that team in that phase, across both innings.
-- Team subtotal: that team across all phases.
-- Grand total: every team together.


SELECT CASE WHEN GROUPING(i.innings_label) = 0 THEN 'Detail'
            WHEN GROUPING(o.phase)         = 0 THEN 'Team and phase subtotal'
            WHEN GROUPING(t.team_name)     = 0 THEN 'Team subtotal'
            ELSE 'Grand total' END                      AS row_type,
       COALESCE(t.team_name, 'All teams')               AS batting_team,
       COALESCE(o.phase, 'All phases')                  AS phase,
       COALESCE(i.innings_label, 'All innings')         AS innings,
       SUM(f.runs_total)                                AS runs,
       SUM(f.is_legal_ball)                             AS legal_balls,
       ROUND(6.0 * SUM(f.runs_total) / SUM(f.is_legal_ball), 2) AS run_rate
FROM psl_dw.fact_delivery f
JOIN psl_dw.dim_team    t ON t.team_key    = f.batting_team_key
JOIN psl_dw.dim_over    o ON o.over_key    = f.over_key
JOIN psl_dw.dim_innings i ON i.innings_key = f.innings_key
WHERE NOT i.is_super_over
GROUP BY ROLLUP (t.team_name, o.phase, i.innings_label)
ORDER BY t.team_name NULLS LAST,
         CASE o.phase WHEN 'Powerplay' THEN 1 WHEN 'Middle' THEN 2 WHEN 'Death' THEN 3 END NULLS LAST,
         i.innings_label NULLS LAST;














-- CUBE gives every combination of the two columns, which is four kinds of row:
-- Venue and toss decision: one venue with bat or field (14 rows).
-- Venue total: one venue, all decisions (7 rows).
-- Toss decision total: one decision, all venues (2 rows).
-- Grand total (1 row).


WITH mv AS (
    SELECT DISTINCT match_key, venue_key
    FROM psl_dw.fact_match_player
)
SELECT CASE WHEN GROUPING(v.venue_name) = 0 AND GROUPING(m.toss_decision) = 0 THEN 'Venue and toss decision'
            WHEN GROUPING(v.venue_name) = 0 THEN 'Venue total'
            WHEN GROUPING(m.toss_decision) = 0 THEN 'Toss decision total'
            ELSE 'Grand total' END                         AS row_type,
       COALESCE(v.venue_name, 'All venues')                AS venue,
       COALESCE(m.toss_decision, 'All decisions')          AS toss_decision,
       COUNT(*) FILTER (WHERE m.winner <> 'Not Applicable') AS decided_matches,
       COUNT(*) FILTER (WHERE m.winner = m.toss_winner)     AS toss_winner_won,
       ROUND(100.0 * COUNT(*) FILTER (WHERE m.winner = m.toss_winner)
             / NULLIF(COUNT(*) FILTER (WHERE m.winner <> 'Not Applicable'), 0), 1) AS toss_winner_win_pct
FROM psl_dw.dim_match m
JOIN mv                 ON mv.match_key = m.match_key
JOIN psl_dw.dim_venue v ON v.venue_key  = mv.venue_key
GROUP BY CUBE (v.venue_name, m.toss_decision)
ORDER BY v.venue_name NULLS LAST, m.toss_decision NULLS LAST;









/*
SUMMARY: psl_olap.sql

Two OLAP queries on the star schema in psl_dw. GROUPING() with CASE labels each
subtotal row, and COALESCE replaces the NULLs of rolled-up columns with a label.
Super overs are left out of the ROLLUP.

1. ROLLUP: batting team > phase > innings, measure runs
   81 rows: 48 detail rows, 24 team and phase subtotals, 8 team subtotals and
   1 grand total of 114,934 runs in 80,770 legal balls (run rate 8.54).
   The 8 team subtotals add up to the grand total. The death overs have the
   highest run rate for every team and the middle overs the lowest.
2. CUBE: venue x toss decision, measure toss winner's win percentage
   24 rows: 14 venue and decision rows, 7 venue totals, 2 decision totals and
   1 grand total (350 decided matches, 205 toss winner wins, 58.6%).
   Dubai has the strongest toss effect (69.5%) and Multan the weakest (37.5%).
   Venue and decision rows with only a few matches should not be used for
   decisions.

Checked results: grand totals agree with the earlier phase and toss results,
and the subtotals add up to the grand totals in both queries.
*/








































































































































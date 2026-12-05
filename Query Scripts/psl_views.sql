-- psl_views.sql File which has the reporting views as mentioned in phase 3 and dont worry its me ghulam murtaza




-- View 1: vw_monthly_performance
CREATE OR REPLACE VIEW psl_reporting.vw_monthly_performance AS
WITH m AS (
    SELECT ma.season,
           dd.year,
           dd.month_no,
           dd.month_name,
           MAKE_DATE(dd.year, dd.month_no, 1) AS month_start,
           COUNT(DISTINCT f.match_key)        AS matches,
           SUM(f.runs_total)                  AS runs,
           SUM(f.wicket_count)                AS wickets,
           SUM(f.is_legal_ball)               AS legal_balls
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match   ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_date    dd ON dd.date_key   = f.date_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY ma.season, dd.year, dd.month_no, dd.month_name
),
t AS (
    SELECT *, 1.0 * runs / matches AS rpm
    FROM m
)
SELECT season,
       year,
       month_no,
       month_name,
       month_start,
       matches,
       runs,
       wickets,
       legal_balls,
       ROUND(6.0 * runs / legal_balls, 2) AS run_rate,
       ROUND(rpm, 1)                      AS runs_per_match,
       ROUND(100.0 * (rpm - LAG(rpm) OVER (PARTITION BY season ORDER BY month_start))
             / NULLIF(LAG(rpm) OVER (PARTITION BY season ORDER BY month_start), 0), 1) AS growth_pct
FROM t;

SELECT * FROM psl_reporting.vw_monthly_performance
ORDER BY month_start;








-- View 2: vw_player_analysis

CREATE OR REPLACE VIEW psl_reporting.vw_player_analysis AS
WITH played AS (
    SELECT ma.season, f.player_key, COUNT(*) AS matches_played
    FROM psl_dw.fact_match_player f
    JOIN psl_dw.dim_match ma ON ma.match_key = f.match_key
    WHERE f.player_key <> -1
    GROUP BY ma.season, f.player_key
),
bat AS (
    SELECT ma.season, f.batter_key AS player_key,
           SUM(f.runs_batter) AS runs,
           SUM(f.balls_faced) AS balls_faced
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match   ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY ma.season, f.batter_key
),
outs AS (
    SELECT ma.season, f.dismissed_player_key AS player_key,
           COUNT(*) AS dismissals
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match          ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_innings        i  ON i.innings_key = f.innings_key
    JOIN psl_dw.dim_dismissal_type dt ON dt.dismissal_type_key = f.dismissal_type_key
    WHERE dt.counts_as_wicket AND NOT i.is_super_over
    GROUP BY ma.season, f.dismissed_player_key
),
bowl AS (
    SELECT ma.season, f.bowler_key AS player_key,
           SUM(f.is_legal_ball) AS balls_bowled,
           SUM(f.runs_conceded) AS runs_conceded,
           SUM(CASE WHEN dt.credited_to_bowler THEN f.wicket_count ELSE 0 END) AS wickets
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match          ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_innings        i  ON i.innings_key = f.innings_key
    JOIN psl_dw.dim_dismissal_type dt ON dt.dismissal_type_key = f.dismissal_type_key
    WHERE NOT i.is_super_over
    GROUP BY ma.season, f.bowler_key
)
SELECT p.season,
       pl.player_name,
       p.matches_played,
       COALESCE(b.runs, 0)         AS runs,
       COALESCE(b.balls_faced, 0)  AS balls_faced,
       COALESCE(o.dismissals, 0)   AS dismissals,
       ROUND(1.0 * b.runs / NULLIF(o.dismissals, 0), 2)    AS batting_average,
       ROUND(100.0 * b.runs / NULLIF(b.balls_faced, 0), 2) AS strike_rate,
       COALESCE(w.balls_bowled, 0)  AS balls_bowled,
       COALESCE(w.runs_conceded, 0) AS runs_conceded,
       COALESCE(w.wickets, 0)       AS wickets,
       ROUND(6.0 * w.runs_conceded / NULLIF(w.balls_bowled, 0), 2) AS economy,
       CASE WHEN COALESCE(b.balls_faced, 0) >= 60 AND COALESCE(w.balls_bowled, 0) >= 60 THEN 'All-rounder'
            WHEN COALESCE(b.balls_faced, 0) >= 60 THEN 'Batter'
            WHEN COALESCE(w.balls_bowled, 0) >= 60 THEN 'Bowler'
            ELSE 'Squad player' END AS player_role
FROM played p
JOIN psl_dw.dim_player pl ON pl.player_key = p.player_key
LEFT JOIN bat  b ON b.season = p.season AND b.player_key = p.player_key
LEFT JOIN outs o ON o.season = p.season AND o.player_key = p.player_key
LEFT JOIN bowl w ON w.season = p.season AND w.player_key = p.player_key;

SELECT COUNT(*)            AS rows,
       SUM(matches_played) AS matches_played,
       SUM(wickets)        AS wickets,
       SUM(runs)           AS runs
FROM psl_reporting.vw_player_analysis;









-- View 3: vw_team_performance

CREATE OR REPLACE VIEW psl_reporting.vw_team_performance AS
WITH played AS (
    SELECT season,
           team,
           COUNT(*)                                                         AS matches,
           COUNT(*) FILTER (WHERE winner = team)                            AS wins,
           COUNT(*) FILTER (WHERE winner <> 'Not Applicable' AND winner <> team) AS losses,
           COUNT(*) FILTER (WHERE winner = 'Not Applicable')                AS no_winner
    FROM (SELECT season, winner, team1 AS team FROM psl_dw.dim_match
          UNION ALL
          SELECT season, winner, team2 AS team FROM psl_dw.dim_match) x
    GROUP BY season, team
),
scored AS (
    SELECT ma.season, t.team_name AS team,
           SUM(f.runs_total)    AS runs_scored,
           SUM(f.is_legal_ball) AS balls_batted,
           SUM(f.wicket_count)  AS wickets_lost
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match   ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_team    t  ON t.team_key    = f.batting_team_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY ma.season, t.team_name
),
conceded AS (
    SELECT ma.season, t.team_name AS team,
           SUM(f.runs_total)    AS runs_conceded,
           SUM(f.is_legal_ball) AS balls_bowled,
           SUM(f.wicket_count)  AS wickets_taken
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match   ma ON ma.match_key  = f.match_key
    JOIN psl_dw.dim_team    t  ON t.team_key    = f.bowling_team_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY ma.season, t.team_name
)
SELECT p.season,
       p.team AS team_name,
       p.matches,
       p.wins,
       p.losses,
       p.no_winner,
       ROUND(100.0 * p.wins / NULLIF(p.wins + p.losses, 0), 1)      AS win_pct,
       s.runs_scored,
       s.balls_batted,
       s.wickets_lost,
       c.runs_conceded,
       c.balls_bowled,
       c.wickets_taken,
       ROUND(6.0 * s.runs_scored   / NULLIF(s.balls_batted, 0), 2)  AS batting_run_rate,
       ROUND(6.0 * c.runs_conceded / NULLIF(c.balls_bowled, 0), 2)  AS bowling_run_rate,
       ROUND(6.0 * s.runs_scored   / NULLIF(s.balls_batted, 0)
           - 6.0 * c.runs_conceded / NULLIF(c.balls_bowled, 0), 2)  AS run_rate_difference
FROM played p
LEFT JOIN scored   s ON s.season = p.season AND s.team = p.team
LEFT JOIN conceded c ON c.season = p.season AND c.team = p.team;

SELECT COUNT(*)           AS rows,
       SUM(matches)       AS matches,
       SUM(wins)          AS wins,
       SUM(losses)        AS losses,
       SUM(no_winner)     AS no_winner,
       SUM(runs_scored)   AS runs_scored,
       SUM(runs_conceded) AS runs_conceded
FROM psl_reporting.vw_team_performance;










/*
SUMMARY: psl_views.sql

Three dashboard views in psl_reporting, matching the three views in the Phase 3
brief (monthly sales, customer analysis, product performance). Each view keeps
raw sums and counts next to its ratios, so Power BI can recalculate any ratio
under a filter. Super overs are left out.

1. vw_monthly_performance   (monthly sales)
   One row per season and month (24 rows): matches, runs, wickets, legal balls,
   run rate, runs per match, and month-on-month growth. Growth is calculated
   within a season, so a month is never compared with a different season.
2. vw_player_analysis       (customer analysis)
   One row per player and season (1,347 rows): matches played, batting
   (runs, balls, dismissals, average, strike rate), bowling (balls, runs,
   wickets, economy) and a player_role segment. A player is a Batter or a
   Bowler with at least 60 balls faced or bowled in the season, an All-rounder
   with both, and a Squad player otherwise.
3. vw_team_performance      (product performance)
   One row per team and season (72 rows): matches, wins, losses, no-winner
   matches, win percentage, runs scored and conceded, wickets lost and taken,
   batting and bowling run rate, and their difference.

Checked results:
- vw_monthly_performance: 24 rows, 357 matches, growth correct in 2020/21.
- vw_player_analysis: 7,858 matches played (squad table size), 4,156 wickets
  credited to bowlers, 109,036 runs (109,117 bat runs minus 81 in super overs).
- vw_team_performance: 714 team-matches, 350 wins and 350 losses, 14
  no-winner team-matches, and 114,934 runs scored equal to runs conceded.
*/














































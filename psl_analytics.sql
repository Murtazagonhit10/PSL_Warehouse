
-- Analytics Check SQL File


-- Query 1: season trend with growth
WITH s AS (
    SELECT m.season,
           MIN(dd.full_date)               AS first_match,
           COUNT(DISTINCT m.match_key)     AS matches,
           SUM(f.runs_total)               AS runs,
           SUM(f.wicket_count)             AS wickets,
           SUM(f.is_legal_ball)            AS legal_balls
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_match   m  ON m.match_key   = f.match_key
    JOIN psl_dw.dim_date    dd ON dd.date_key   = f.date_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY m.season
),
t AS (
    SELECT *, 1.0 * runs / matches AS runs_per_match
    FROM s
)
SELECT season,
       matches,
       runs,
       wickets,
       ROUND(6.0 * runs / legal_balls, 2) AS run_rate,
       ROUND(runs_per_match, 1)           AS runs_per_match,
       ROUND(100.0 * (runs_per_match - LAG(runs_per_match) OVER (ORDER BY first_match))
             / NULLIF(LAG(runs_per_match) OVER (ORDER BY first_match), 0), 1) AS growth_pct
FROM t
ORDER BY first_match;


-- Scoring is rising: Runs per match went from 288 in 2015/16 to about 340 in 2026, and the run rate went from 7.60 to about 9.10 per over. 
-- PSL matches have become higher scoring.
-- Peak: 2022/23 had the highest scoring, at 354 runs per match and a 9.21 run rate.
-- Dips: 2021 (-2.6%), 2023/24 (-3.8%) and 2025 (-3.4%) all scored less per match than the season before. 2020/21 had the biggest jump, +7.0%.









-- Query 2: batting first vs chasing.
WITH inn AS (
    SELECT f.match_key,
           i.innings_no,
           f.batting_team_key,
           SUM(f.runs_total)    AS runs,
           SUM(f.wicket_count)  AS wickets,
           SUM(f.is_legal_ball) AS balls
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_innings i ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY f.match_key, i.innings_no, f.batting_team_key
)
SELECT CASE inn.innings_no WHEN 1 THEN 'Batting first' ELSE 'Chasing' END AS batting_side,
       COUNT(*)                                   AS innings,
       ROUND(AVG(inn.runs), 1)                    AS avg_runs,
       ROUND(AVG(inn.wickets), 1)                 AS avg_wickets,
       ROUND(6.0 * SUM(inn.runs) / SUM(inn.balls), 2) AS run_rate,
       COUNT(*) FILTER (WHERE m.winner = t.team_name)             AS wins,
       COUNT(*) FILTER (WHERE m.winner <> 'Not Applicable')       AS decided,
       ROUND(100.0 * COUNT(*) FILTER (WHERE m.winner = t.team_name)
             / NULLIF(COUNT(*) FILTER (WHERE m.winner <> 'Not Applicable'), 0), 1) AS win_pct
FROM inn
JOIN psl_dw.dim_match m ON m.match_key = inn.match_key
JOIN psl_dw.dim_team  t ON t.team_key  = inn.batting_team_key
GROUP BY inn.innings_no
ORDER BY inn.innings_no;


-- Chasing wins more: The chasing side won 56.3% of the decided matches, against 43.7% for the side batting first.
-- Why chasers score less: They average 154.1 runs against 169.1 for the first innings. That is not weaker batting. A chase stops as soon as the target is passed, so many innings end early, and the run rate is nearly the same (8.45 against 8.62).
-- Innings counts: There are 357 first innings but 354 second innings, because the 3 no-result matches never had a full second innings.
-- Wickets: The two sides lose about the same number (6.5 and 6.1).









-- Query 3: top 10 run scorers with batting average and strike rate
WITH bat AS (
    SELECT f.batter_key,
           COUNT(DISTINCT (f.match_key, f.innings_key)) AS innings,
           SUM(f.runs_batter)                           AS runs,
           SUM(f.balls_faced)                           AS balls
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_innings i ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY f.batter_key
),
outs AS (
    SELECT f.dismissed_player_key AS player_key,
           COUNT(*)               AS dismissals
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_dismissal_type dt ON dt.dismissal_type_key = f.dismissal_type_key
    JOIN psl_dw.dim_innings i         ON i.innings_key = f.innings_key
    WHERE dt.counts_as_wicket AND NOT i.is_super_over
    GROUP BY f.dismissed_player_key
)
SELECT RANK() OVER (ORDER BY bat.runs DESC) AS rank,
       p.player_name,
       bat.innings,
       bat.runs,
       bat.balls,
       COALESCE(o.dismissals, 0)                                      AS dismissals,
       ROUND(1.0 * bat.runs / NULLIF(o.dismissals, 0), 2)             AS batting_average,
       ROUND(100.0 * bat.runs / NULLIF(bat.balls, 0), 2)              AS strike_rate
FROM bat
JOIN psl_dw.dim_player p ON p.player_key = bat.batter_key
LEFT JOIN outs o         ON o.player_key = bat.batter_key
WHERE p.player_key <> -1
ORDER BY bat.runs DESC
LIMIT 10;



-- Babar Azam is the leading run scorer by a distance, 1,015 runs ahead of Fakhar Zaman, and he has the best average (47.10) of the top 10. His strike rate (129.70) is only average, though. He scores a lot of runs, but not quickly.
-- Fast scorers: Munro (149.82), Rossouw (145.80) and Fakhar Zaman (143.13) score fastest. Munro has only 54 innings, which is why he sits ninth on runs.
-- Reliable but slower: Rizwan has the second-best average (39.65) with a strike rate of 128.02. Hafeez has the lowest strike rate (123.30) in the list.
-- Shadab Khan is a bowling all-rounder, so his average of 21.73 is the lowest here. He bats lower in the order, so he scores fewer runs per dismissal.








-- Query 4: top 10 wicket takers
WITH b AS (
    SELECT f.bowler_key,
           SUM(f.is_legal_ball)  AS balls,
           SUM(f.runs_conceded)  AS runs,
           SUM(CASE WHEN dt.credited_to_bowler THEN f.wicket_count ELSE 0 END) AS wickets
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_dismissal_type dt ON dt.dismissal_type_key = f.dismissal_type_key
    JOIN psl_dw.dim_innings i         ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY f.bowler_key
)
SELECT RANK() OVER (ORDER BY b.wickets DESC) AS rank,
       p.player_name,
       b.balls,
       b.runs,
       b.wickets,
       ROUND(6.0 * b.runs / NULLIF(b.balls, 0), 2)    AS economy,
       ROUND(1.0 * b.runs / NULLIF(b.wickets, 0), 2)  AS bowling_average,
       ROUND(1.0 * b.balls / NULLIF(b.wickets, 0), 1) AS strike_rate
FROM b
JOIN psl_dw.dim_player p ON p.player_key = b.bowler_key
WHERE p.player_key <> -1
ORDER BY b.wickets DESC, b.runs
LIMIT 10;



-- Hasan Ali has the most wickets (140), with Shaheen Shah Afridi two behind (138). Hasan has taken more wickets, but Shaheen is the more efficient bowler: a better economy (7.96 against 8.25) and a better average (20.07 against 22.51).
-- Economy: Imad Wasim is the tightest at 7.09, but he takes a wicket only every 24 balls, the slowest in the list. Shadab Khan (7.64) and Wahab Riaz (7.80) are the best balance of economy and wickets.
-- Expensive but dangerous: Haris Rauf (9.35) and Abbas Afridi (9.70) concede the most per over, but they strike often. Abbas takes a wicket every 13.6 balls, the best in the list, from only 928 balls, so he is the most effective per ball.
-- The three measures: Wickets, economy and strike rate tell different stories. That is a useful point for the Business Insights Report.







-- Query 5: team results by season.
WITH played AS (
    SELECT season, match_id, winner, team1 AS team FROM psl_dw.dim_match
    UNION ALL
    SELECT season, match_id, winner, team2 AS team FROM psl_dw.dim_match
),
t AS (
    SELECT season,
           team,
           COUNT(*)                                                        AS matches,
           COUNT(*) FILTER (WHERE winner = team)                           AS wins,
           COUNT(*) FILTER (WHERE winner <> 'Not Applicable' AND winner <> team) AS losses,
           COUNT(*) FILTER (WHERE winner = 'Not Applicable')               AS no_winner
    FROM played
    GROUP BY season, team
)
SELECT season,
       team,
       matches,
       wins,
       losses,
       no_winner,
       ROUND(100.0 * wins / NULLIF(wins + losses, 0), 1)            AS win_pct,
       RANK() OVER (PARTITION BY season ORDER BY wins DESC)         AS rank_in_season
FROM t
ORDER BY season, rank_in_season, team;







-- Query 6: monthly performance.
WITH m AS (
    SELECT dd.year,
           dd.month_no,
           dd.month_name,
           COUNT(DISTINCT f.match_key) AS matches,
           SUM(f.runs_total)           AS runs,
           SUM(f.is_legal_ball)        AS balls
    FROM psl_dw.fact_delivery f
    JOIN psl_dw.dim_date    dd ON dd.date_key   = f.date_key
    JOIN psl_dw.dim_innings i  ON i.innings_key = f.innings_key
    WHERE NOT i.is_super_over
    GROUP BY dd.year, dd.month_no, dd.month_name
),
t AS (
    SELECT *, 1.0 * runs / matches AS runs_per_match
    FROM m
)
SELECT year,
       month_name,
       matches,
       runs,
       ROUND(6.0 * runs / balls, 2) AS run_rate,
       ROUND(runs_per_match, 1)     AS runs_per_match,
       SUM(runs) OVER (PARTITION BY year ORDER BY month_no) AS runs_so_far_in_year,
       ROUND(100.0 * (runs_per_match - LAG(runs_per_match) OVER (PARTITION BY year ORDER BY month_no))
             / NULLIF(LAG(runs_per_match) OVER (PARTITION BY year ORDER BY month_no), 0), 1) AS growth_pct
FROM t
ORDER BY year, month_no;










/*
SUMMARY: psl_analytics.sql

Six analytical queries on the star schema in psl_dw. They use SUM, AVG, COUNT,
FILTER, window functions (LAG, RANK, running SUM) and Top-N. Super overs are
left out of every query. Ratios are calculated from summed counts, and Top-N
is applied after the aggregation.

Q1  Season trend with growth
    Matches, runs, wickets, run rate, runs per match, and growth against the
    previous season (LAG). Runs per match rose from 288.4 in 2015/16 to 339.7
    in 2026, peaking at 354.4 in 2022/23. Run rate rose from 7.60 to 9.10.
Q2  Batting first vs chasing
    Average innings total (169.1 vs 154.1), average wickets, run rate, wins.
    Chasing teams won 197 of the 350 decided matches (56.3%).
Q3  Top 10 run scorers
    Runs, balls, dismissals, batting average and strike rate.
    Babar Azam leads with 4,380 runs, average 47.10, strike rate 129.70.
Q4  Top 10 wicket takers
    Wickets credited to the bowler, economy, bowling average and strike rate.
    Hasan Ali leads with 140 wickets; Shaheen Shah Afridi has 138 with the
    better economy and average.
Q5  Team results by season
    Matches, wins, losses, no-winner matches, win percentage, and rank within
    the season (RANK with PARTITION BY).
Q6  Monthly performance
    Matches, runs, run rate, runs per match, running total of runs in the year,
    and month-on-month growth. Growth is calculated within a calendar year, so
    a month is not compared with an unrelated season.

Checked results:
- Q2 wins (153 + 197) equal the 350 decided matches found earlier.
- Q6 covers all 357 matches, and its months add up to the Q1 season totals.
- Q3 and Q4 averages and rates were recalculated by hand from the output.
*/




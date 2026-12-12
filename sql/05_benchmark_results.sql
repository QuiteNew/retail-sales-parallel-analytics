/* =====================================================================
   05_benchmark_results.sql
   Turns dbo.BenchmarkResults into the tables and numbers for the report.
   Run each SELECT separately (select it, press F5) and use
   "Results to Grid" -> right-click -> "Save Results As..." or copy with
   headers into the report / Excel.
   Times are the AVERAGE of the 3 timed warm runs, in milliseconds.
   ===================================================================== */
USE RetailSalesDW;
SET NOCOUNT ON;

/* ---- R1. Average elapsed time (ms) per design, query and MAXDOP ------ */
SELECT r.Setup,
       q.QueryName,
       CAST(AVG(CASE WHEN r.MaxDop = 1 THEN CAST(r.ElapsedMs AS float) END) AS decimal(12,0)) AS ms_dop1,
       CAST(AVG(CASE WHEN r.MaxDop = 2 THEN CAST(r.ElapsedMs AS float) END) AS decimal(12,0)) AS ms_dop2,
       CAST(AVG(CASE WHEN r.MaxDop = 4 THEN CAST(r.ElapsedMs AS float) END) AS decimal(12,0)) AS ms_dop4
FROM dbo.BenchmarkResults AS r
JOIN dbo.BenchmarkQueries AS q ON q.QueryId = r.QueryId
GROUP BY r.Setup, q.QueryId, q.QueryName
ORDER BY r.Setup, q.QueryId;

/* ---- R2. Parallel speed-up and efficiency inside each design ---------
   speedup    = time at MAXDOP 1 / time at MAXDOP n
   efficiency = speedup / n   (1.00 = perfect linear scaling)            */
WITH t AS
(
    SELECT r.Setup, r.QueryId, r.MaxDop, AVG(CAST(r.ElapsedMs AS float)) AS ms
    FROM dbo.BenchmarkResults AS r
    GROUP BY r.Setup, r.QueryId, r.MaxDop
)
SELECT t1.Setup,
       q.QueryName,
       CAST(t1.ms / NULLIF(t2.ms, 0) AS decimal(6,2))       AS speedup_dop2,
       CAST(t1.ms / NULLIF(t4.ms, 0) AS decimal(6,2))       AS speedup_dop4,
       CAST(t1.ms / NULLIF(t4.ms, 0) / 4.0 AS decimal(6,2)) AS efficiency_dop4
FROM t AS t1
JOIN t AS t2 ON t2.Setup = t1.Setup AND t2.QueryId = t1.QueryId AND t2.MaxDop = 2
JOIN t AS t4 ON t4.Setup = t1.Setup AND t4.QueryId = t1.QueryId AND t4.MaxDop = 4
JOIN dbo.BenchmarkQueries AS q ON q.QueryId = t1.QueryId
WHERE t1.MaxDop = 1
ORDER BY t1.Setup, t1.QueryId;

/* ---- R3. Overall comparison against the traditional design -----------
   Baseline serial (A, MAXDOP 1) is the reference "traditional DBMS" setup.
   For every query: its time, the best time of designs B and C, and how
   many times faster they are.                                           */
WITH t AS
(
    SELECT r.Setup, r.QueryId, r.MaxDop, AVG(CAST(r.ElapsedMs AS float)) AS ms
    FROM dbo.BenchmarkResults AS r
    GROUP BY r.Setup, r.QueryId, r.MaxDop
),
ref AS (SELECT QueryId, ms AS base_ms FROM t WHERE Setup LIKE N'A:%' AND MaxDop = 1),
bestB AS (SELECT QueryId, MIN(ms) AS ms FROM t WHERE Setup LIKE N'B:%' GROUP BY QueryId),
bestC AS (SELECT QueryId, MIN(ms) AS ms FROM t WHERE Setup LIKE N'C:%' GROUP BY QueryId)
SELECT q.QueryName,
       CAST(ref.base_ms AS decimal(12,0))                      AS A_serial_ms,
       CAST(bestB.ms    AS decimal(12,0))                      AS B_best_ms,
       CAST(ref.base_ms / NULLIF(bestB.ms, 0) AS decimal(8,2)) AS B_times_faster,
       CAST(bestC.ms    AS decimal(12,0))                      AS C_best_ms,
       CAST(ref.base_ms / NULLIF(bestC.ms, 0) AS decimal(8,2)) AS C_times_faster
FROM ref
JOIN bestB ON bestB.QueryId = ref.QueryId
JOIN bestC ON bestC.QueryId = ref.QueryId
JOIN dbo.BenchmarkQueries AS q ON q.QueryId = ref.QueryId
ORDER BY ref.QueryId;

/* ---- R4. Effect of partitioning alone (same MAXDOP, A vs B) ---------- */
WITH t AS
(
    SELECT r.Setup, r.QueryId, r.MaxDop, AVG(CAST(r.ElapsedMs AS float)) AS ms
    FROM dbo.BenchmarkResults AS r
    GROUP BY r.Setup, r.QueryId, r.MaxDop
)
SELECT q.QueryName,
       a.MaxDop,
       CAST(a.ms AS decimal(12,0))                      AS A_ms,
       CAST(b.ms AS decimal(12,0))                      AS B_ms,
       CAST(a.ms / NULLIF(b.ms, 0) AS decimal(8,2))     AS A_over_B
FROM t AS a
JOIN t AS b ON b.QueryId = a.QueryId AND b.MaxDop = a.MaxDop AND b.Setup LIKE N'B:%'
JOIN dbo.BenchmarkQueries AS q ON q.QueryId = a.QueryId
WHERE a.Setup LIKE N'A:%' AND q.QueryId IN (5, 6)       -- date-filtered queries benefit from partition elimination
ORDER BY a.QueryId, a.MaxDop;

/* ---- R5. CPU time versus elapsed time (evidence of parallel execution)
   cpu/elapsed > 1 means several cores worked at the same time.
   CPU time is approximate (read from sys.dm_exec_requests).             */
SELECT r.Setup,
       r.MaxDop,
       CAST(AVG(CAST(r.ElapsedMs AS float)) AS decimal(12,0))                         AS avg_elapsed_ms,
       CAST(AVG(CAST(r.CpuMs AS float)) AS decimal(12,0))                             AS avg_cpu_ms,
       CAST(AVG(CAST(r.CpuMs AS float)) / NULLIF(AVG(CAST(r.ElapsedMs AS float)), 0) AS decimal(6,2)) AS cpu_to_elapsed
FROM dbo.BenchmarkResults AS r
GROUP BY r.Setup, r.MaxDop
ORDER BY r.Setup, r.MaxDop;

/* ---- R6. Run-to-run variation (are the measurements trustworthy?) ----
   Small spread = stable measurement. Report this in the evaluation.     */
SELECT r.Setup, r.MaxDop, q.QueryName,
       MIN(r.ElapsedMs) AS min_ms, MAX(r.ElapsedMs) AS max_ms,
       CAST(STDEV(CAST(r.ElapsedMs AS float)) AS decimal(12,1)) AS stdev_ms
FROM dbo.BenchmarkResults AS r
JOIN dbo.BenchmarkQueries AS q ON q.QueryId = r.QueryId
GROUP BY r.Setup, r.MaxDop, q.QueryId, q.QueryName
ORDER BY r.Setup, r.MaxDop, q.QueryId;

/* ---- R7. Raw data for charts in Excel -------------------------------- */
SELECT Setup, MaxDop, QueryId, RunNo, ElapsedMs, CpuMs
FROM dbo.BenchmarkResults
ORDER BY Setup, MaxDop, QueryId, RunNo;

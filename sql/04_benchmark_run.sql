/* =====================================================================
   04_benchmark_run.sql
   THE EXPERIMENT. One script, one click, all numbers for the report.

   It runs 7 analytical queries against 3 physical designs at 3 degrees
   of parallelism:

       designs : A Baseline | B Partitioned rowstore | C Partitioned columnstore
       MAXDOP  : 1, 2, 4      (add 8 below if you run Developer edition)
       queries : Q1 .. Q7     (see dbo.BenchmarkQueries)

   For every combination: 1 warm-up run (discarded) + 3 timed runs.
   Results are stored in dbo.BenchmarkResults; view them with
   05_benchmark_results.sql.

   Before you press F5:
     * Do NOT turn on "Include Actual Execution Plan" (Ctrl+M) - it distorts timings.
     * Close other heavy programs (browser tabs, games, VMs).
     * Laptop: plug in the charger and use the High Performance power plan.
     * Every query writes into a temp table (SELECT ... INTO #out), so no
       result grids are produced and network/UI time is not measured.

   Run time: about 5-20 minutes depending on your machine.
   Safe to re-run; each run replaces the previous results.
   ===================================================================== */
USE RetailSalesDW;
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM dbo.FactSales_Columnstore)
    THROW 50004, N'Fact tables are empty. Run scripts 02 and 03 first.', 1;

IF OBJECT_ID(N'dbo.BenchmarkResults') IS NOT NULL DROP TABLE dbo.BenchmarkResults;
IF OBJECT_ID(N'dbo.BenchmarkQueries') IS NOT NULL DROP TABLE dbo.BenchmarkQueries;

CREATE TABLE dbo.BenchmarkQueries
(
    QueryId    tinyint       NOT NULL PRIMARY KEY,
    QueryName  nvarchar(100) NOT NULL,
    QueryText  nvarchar(max) NOT NULL
);

CREATE TABLE dbo.BenchmarkResults
(
    ResultId   int IDENTITY(1,1) PRIMARY KEY,
    RunAt      datetime2     NOT NULL DEFAULT SYSDATETIME(),
    Setup      nvarchar(40)  NOT NULL,
    FactTable  sysname       NOT NULL,
    MaxDop     tinyint       NOT NULL,
    QueryId    tinyint       NOT NULL,
    RunNo      tinyint       NOT NULL,
    ElapsedMs  int           NOT NULL,
    CpuMs      int           NULL          -- approximate CPU time of the statement
);

/* ---------------------------------------------------------------------
   The query workload. {FACT} is replaced by the fact table under test.
   No trailing semicolons: " OPTION (MAXDOP n)" is appended automatically.
   --------------------------------------------------------------------- */
INSERT INTO dbo.BenchmarkQueries (QueryId, QueryName, QueryText) VALUES
(1, N'Q1 Full-scan KPI totals',
N'SELECT COUNT_BIG(*) AS Transactions, SUM(f.Quantity) AS Units, SUM(f.SalesAmount) AS Revenue,
         SUM(f.SalesAmount - f.CostAmount) AS Profit, AVG(f.SalesAmount) AS AvgTicket
  INTO #out
  FROM {FACT} AS f'),

(2, N'Q2 Monthly revenue trend (join DimDate)',
N'SELECT d.[Year], d.[Month], SUM(f.SalesAmount) AS Revenue, SUM(f.Quantity) AS Units
  INTO #out
  FROM {FACT} AS f
  JOIN dbo.DimDate AS d ON d.DateKey = f.DateKey
  GROUP BY d.[Year], d.[Month]
  ORDER BY d.[Year], d.[Month]'),

(3, N'Q3 Revenue by category and region (2 joins)',
N'SELECT p.Category, s.Region, SUM(f.SalesAmount) AS Revenue, SUM(f.SalesAmount - f.CostAmount) AS Profit
  INTO #out
  FROM {FACT} AS f
  JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
  JOIN dbo.DimStore   AS s ON s.StoreKey   = f.StoreKey
  GROUP BY p.Category, s.Region
  ORDER BY Revenue DESC'),

(4, N'Q4 Top 20 products by profit',
N'SELECT TOP (20) p.ProductKey, p.ProductName, SUM(f.SalesAmount - f.CostAmount) AS Profit
  INTO #out
  FROM {FACT} AS f
  JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
  GROUP BY p.ProductKey, p.ProductName
  ORDER BY Profit DESC'),

(5, N'Q5 Top 20 customers in 2024 (one year = 1 of 4 partitions)',
N'SELECT TOP (20) f.CustomerKey, SUM(f.SalesAmount) AS Spend, COUNT_BIG(*) AS Orders
  INTO #out
  FROM {FACT} AS f
  WHERE f.DateKey BETWEEN 20240101 AND 20241231
  GROUP BY f.CustomerKey
  ORDER BY Spend DESC'),

(6, N'Q6 June 2025 drill-down by category (one month)',
N'SELECT p.Category, SUM(f.SalesAmount) AS Revenue, SUM(f.Quantity) AS Units
  INTO #out
  FROM {FACT} AS f
  JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
  WHERE f.DateKey BETWEEN 20250601 AND 20250630
  GROUP BY p.Category
  ORDER BY Revenue DESC'),

(7, N'Q7 Star join: quarter x category x region x segment (4 joins)',
N'SELECT d.[Year], d.[Quarter], p.Category, s.Region, c.Segment, SUM(f.SalesAmount) AS Revenue, SUM(f.Quantity) AS Units
  INTO #out
  FROM {FACT} AS f
  JOIN dbo.DimDate     AS d ON d.DateKey     = f.DateKey
  JOIN dbo.DimProduct  AS p ON p.ProductKey  = f.ProductKey
  JOIN dbo.DimStore    AS s ON s.StoreKey    = f.StoreKey
  JOIN dbo.DimCustomer AS c ON c.CustomerKey = f.CustomerKey
  GROUP BY d.[Year], d.[Quarter], p.Category, s.Region, c.Segment
  ORDER BY d.[Year], d.[Quarter], Revenue DESC');

/* ---------------------------------------------------------------------
   Experiment grid
   --------------------------------------------------------------------- */
DECLARE @setups TABLE (Setup nvarchar(40), FactTable sysname);
INSERT INTO @setups VALUES
    (N'A: Baseline rowstore',        N'dbo.FactSales_Baseline'),
    (N'B: Partitioned rowstore',     N'dbo.FactSales_Partitioned'),
    (N'C: Partitioned columnstore',  N'dbo.FactSales_Columnstore');

DECLARE @dops TABLE (Dop tinyint);
INSERT INTO @dops VALUES (1), (2), (4);        -- Developer edition: add (8)

DECLARE @TimedRuns int = 3;

DECLARE @setup nvarchar(40), @fact sysname, @dop tinyint, @qid tinyint, @qtext nvarchar(max);
DECLARE @sql nvarchar(max), @run int;
DECLARE @t0 datetime2, @t1 datetime2, @cpu0 int, @cpu1 int, @msg nvarchar(200);

DECLARE grid CURSOR LOCAL FAST_FORWARD FOR
    SELECT s.Setup, s.FactTable, d.Dop, q.QueryId, q.QueryText
    FROM @setups AS s CROSS JOIN @dops AS d CROSS JOIN dbo.BenchmarkQueries AS q
    ORDER BY s.Setup, d.Dop, q.QueryId;

OPEN grid;
FETCH NEXT FROM grid INTO @setup, @fact, @dop, @qid, @qtext;

WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = REPLACE(@qtext, N'{FACT}', @fact)
             + N' OPTION (MAXDOP ' + CAST(@dop AS nvarchar(3)) + N');';

    SET @run = 0;                                -- run 0 = warm-up (not stored)
    WHILE @run <= @TimedRuns
    BEGIN
        SELECT @cpu0 = cpu_time FROM sys.dm_exec_requests WHERE session_id = @@SPID;
        SET @t0 = SYSDATETIME();

        EXEC sys.sp_executesql @sql;

        SET @t1 = SYSDATETIME();
        SELECT @cpu1 = cpu_time FROM sys.dm_exec_requests WHERE session_id = @@SPID;

        IF @run > 0
            INSERT INTO dbo.BenchmarkResults (Setup, FactTable, MaxDop, QueryId, RunNo, ElapsedMs, CpuMs)
            VALUES (@setup, @fact, @dop, @qid, @run,
                    DATEDIFF(MILLISECOND, @t0, @t1),
                    CASE WHEN @cpu1 >= @cpu0 THEN @cpu1 - @cpu0 END);

        SET @run += 1;
    END

    SET @msg = @setup + N' | MAXDOP ' + CAST(@dop AS nvarchar(3)) + N' | Q' + CAST(@qid AS nvarchar(3)) + N' done';
    RAISERROR(N'%s', 0, 1, @msg) WITH NOWAIT;

    FETCH NEXT FROM grid INTO @setup, @fact, @dop, @qid, @qtext;
END

CLOSE grid;
DEALLOCATE grid;

SELECT COUNT(*) AS TimedMeasurementsStored FROM dbo.BenchmarkResults;
-- Next: open 05_benchmark_results.sql

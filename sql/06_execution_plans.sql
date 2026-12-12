/* =====================================================================
   06_execution_plans.sql
   Material for the screenshots and the "query processing" section.

   HOW TO USE
     1. In SSMS press Ctrl+M ("Include Actual Execution Plan").
     2. Run ONE numbered block at a time (select it, press F5).
     3. Open the "Execution plan" tab and take a screenshot.
        Right-click the plan -> "Save Execution Plan As..." and save the
        .sqlplan file into the repo folder  plans/  (it is not ignored).
     4. Open the "Messages" tab for the STATISTICS IO / TIME output.

   WHAT TO LOOK FOR (write these observations in the report)
     Block 1 : serial plan - no parallelism icons (yellow double arrows)
     Block 2 : parallel plan - yellow arrows on operators; the
               "Parallelism (Gather Streams / Repartition Streams)" operator;
               operator properties show "Actual Number of Threads"/"Number of Executions"
     Block 3 : Clustered Index Scan on a partitioned table; in the scan's
               Properties, "Actual Partition Count" = 1 of 5 (partition elimination)
     Block 4 : "Columnstore Index Scan (Clustered)"; Properties show
               "Storage = ColumnStore" and "Actual Execution Mode = Batch"
   ===================================================================== */
USE RetailSalesDW;
GO
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
GO

/* ---- Block 1: baseline, forced serial (MAXDOP 1) -------------------- */
SELECT p.Category, s.Region, SUM(f.SalesAmount) AS Revenue
FROM dbo.FactSales_Baseline AS f
JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
JOIN dbo.DimStore   AS s ON s.StoreKey   = f.StoreKey
GROUP BY p.Category, s.Region
ORDER BY Revenue DESC
OPTION (MAXDOP 1);
GO

/* ---- Block 2: same query, parallel (MAXDOP 4) ----------------------- */
SELECT p.Category, s.Region, SUM(f.SalesAmount) AS Revenue
FROM dbo.FactSales_Baseline AS f
JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
JOIN dbo.DimStore   AS s ON s.StoreKey   = f.StoreKey
GROUP BY p.Category, s.Region
ORDER BY Revenue DESC
OPTION (MAXDOP 4);
GO

/* ---- Block 3: partition elimination (one year of four) -------------- */
-- Compare logical reads in the Messages tab: baseline vs partitioned.
SELECT TOP (20) f.CustomerKey, SUM(f.SalesAmount) AS Spend
FROM dbo.FactSales_Baseline AS f
WHERE f.DateKey BETWEEN 20240101 AND 20241231
GROUP BY f.CustomerKey
ORDER BY Spend DESC
OPTION (MAXDOP 4);

SELECT TOP (20) f.CustomerKey, SUM(f.SalesAmount) AS Spend
FROM dbo.FactSales_Partitioned AS f
WHERE f.DateKey BETWEEN 20240101 AND 20241231
GROUP BY f.CustomerKey
ORDER BY Spend DESC
OPTION (MAXDOP 4);
GO

/* ---- Block 4: columnstore, batch mode ------------------------------- */
SELECT p.Category, s.Region, SUM(f.SalesAmount) AS Revenue
FROM dbo.FactSales_Columnstore AS f
JOIN dbo.DimProduct AS p ON p.ProductKey = f.ProductKey
JOIN dbo.DimStore   AS s ON s.StoreKey   = f.StoreKey
GROUP BY p.Category, s.Region
ORDER BY Revenue DESC
OPTION (MAXDOP 4);
GO

SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO

/* ---- Block 5: which partition does each row live in? ---------------- */
-- $PARTITION maps a value to its partition number; useful as a screenshot
-- and to explain query routing in a distributed layout.
SELECT $PARTITION.pf_SalesByYear(DateKey) AS PartitionNo,
       MIN(DateKey) AS MinDateKey, MAX(DateKey) AS MaxDateKey,
       COUNT_BIG(*) AS [Rows]
FROM dbo.FactSales_Partitioned
GROUP BY $PARTITION.pf_SalesByYear(DateKey)
ORDER BY PartitionNo;
GO

/* ---- Block 6: where did SQL Server run my last queries in parallel? --
   Shows plans in cache that contain a parallelism operator.            */
SELECT TOP (10)
       qs.execution_count,
       qs.total_worker_time / 1000   AS total_cpu_ms,
       qs.total_elapsed_time / 1000  AS total_elapsed_ms,
       SUBSTRING(st.text, 1, 120)    AS query_start
FROM sys.dm_exec_query_stats AS qs
CROSS APPLY sys.dm_exec_sql_text(qs.sql_handle) AS st
WHERE st.text LIKE N'%FactSales%'
ORDER BY qs.last_execution_time DESC;
GO

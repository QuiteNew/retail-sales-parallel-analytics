/* =====================================================================
   02_generate_data.sql
   Generates synthetic retail data entirely in T-SQL (no CSV, no Python):

       dbo.DimDate      1,461 rows   (2022-01-01 .. 2025-12-31)
       dbo.DimProduct   2,000 rows   (8 categories)
       dbo.DimStore        50 rows   (5 regions)
       dbo.DimCustomer 100,000 rows
       dbo.FactSales_Baseline  @Rows rows  (default 5,000,000)

   All data is artificial (fake names, example.com e-mails).
   Product popularity is skewed (a few products sell far more than the
   rest), quantities are mostly 1-2, and 40% of sales carry a discount.

   Run time: roughly 1-4 minutes for 5 million rows.
   If your machine is slow, set @Rows to 2000000.
   Run this script in ONE go (do not run it in pieces).
   To regenerate from scratch, re-run 01_create_database.sql first.
   ===================================================================== */
USE RetailSalesDW;
SET NOCOUNT ON;

IF EXISTS (SELECT 1 FROM dbo.FactSales_Baseline)
    THROW 50001, N'Data already generated. Re-run 01_create_database.sql to start from scratch.', 1;

/* ------------------------- parameters ------------------------------- */
DECLARE @Rows      int = 5000000;   -- total fact rows (4 equal yearly batches)
DECLARE @Products  int = 2000;
DECLARE @Stores    int = 50;
DECLARE @Customers int = 100000;

DECLARE @PerYear int    = @Rows / 4;
DECLARE @year    int    = 2022;
DECLARE @start   date;
DECLARE @days    int;
DECLARE @nextKey bigint = 1;

/* ------------------------- DimDate ---------------------------------- */
;WITH n AS
(
    SELECT TOP (1461) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS int) - 1 AS i
    FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b
)
INSERT INTO dbo.DimDate (DateKey, FullDate, [Year], [Quarter], [Month], MonthName, DayOfMonth, DayOfWeek, IsWeekend)
SELECT CONVERT(int, CONVERT(char(8), x.d, 112)),
       x.d,
       YEAR(x.d),
       DATEPART(QUARTER, x.d),
       MONTH(x.d),
       DATENAME(MONTH, x.d),
       DAY(x.d),
       (DATEDIFF(DAY, '19000101', x.d) % 7) + 1,                       -- 1 = Monday (1900-01-01 was a Monday)
       CASE WHEN DATEDIFF(DAY, '19000101', x.d) % 7 IN (5, 6) THEN 1 ELSE 0 END
FROM n
CROSS APPLY (SELECT DATEADD(DAY, n.i, CONVERT(date, '20220101')) AS d) AS x;

/* ------------------------- DimProduct ------------------------------- */
IF OBJECT_ID('tempdb..#p') IS NOT NULL DROP TABLE #p;

SELECT TOP (@Products)
       CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS int) AS i,
       RAND(CHECKSUM(NEWID())) AS r1,
       RAND(CHECKSUM(NEWID())) AS r2
INTO #p
FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b;

INSERT INTO dbo.DimProduct (ProductKey, ProductName, Category, Brand, UnitPrice, UnitCost)
SELECT p.i,
       c.Category + N' item ' + CAST(p.i AS nvarchar(10)),
       c.Category,
       N'Brand ' + RIGHT(N'00' + CAST(p.i % 40 AS nvarchar(3)), 2),
       pr.Price,
       CONVERT(decimal(10,2), pr.Price * (0.45 + 0.35 * p.r2))           -- cost = 45%..80% of price
FROM #p AS p
CROSS APPLY (SELECT CHOOSE((p.i - 1) % 8 + 1,
                           N'Electronics', N'Clothing', N'Home & Garden', N'Grocery',
                           N'Sports & Outdoors', N'Beauty', N'Toys & Games', N'Books & Media') AS Category,
                    CHOOSE((p.i - 1) % 8 + 1, 300.0, 40.0, 60.0, 5.0, 80.0, 25.0, 30.0, 15.0) AS BasePrice) AS c
CROSS APPLY (SELECT CONVERT(decimal(10,2), c.BasePrice * (0.5 + 1.5 * p.r1)) AS Price) AS pr;

/* ------------------------- DimStore --------------------------------- */
INSERT INTO dbo.DimStore (StoreKey, StoreName, City, Region, StoreType)
SELECT s.i,
       N'Store ' + RIGHT(N'00' + CAST(s.i AS nvarchar(3)), 2),
       N'City '  + RIGHT(N'00' + CAST(s.i AS nvarchar(3)), 2),
       CHOOSE((s.i - 1) % 5 + 1, N'North', N'South', N'East', N'West', N'Central'),
       CHOOSE((s.i - 1) % 3 + 1, N'Hypermarket', N'Supermarket', N'Express')
FROM (SELECT TOP (@Stores) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS int) AS i
      FROM sys.all_objects) AS s;

/* ------------------------- DimCustomer ------------------------------ */
IF OBJECT_ID('tempdb..#c') IS NOT NULL DROP TABLE #c;

SELECT TOP (@Customers)
       CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS int) AS i,
       RAND(CHECKSUM(NEWID())) AS r
INTO #c
FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b;

INSERT INTO dbo.DimCustomer (CustomerKey, FirstName, LastName, Email, Segment, Region)
SELECT c.i,
       n.fn,
       n.ln,
       LOWER(n.fn) + N'.' + LOWER(n.ln) + CAST(c.i AS nvarchar(10)) + N'@example.com',
       CASE WHEN c.r < 0.60 THEN N'Regular'
            WHEN c.r < 0.80 THEN N'Premium'
            WHEN c.r < 0.92 THEN N'Student'
            ELSE N'Corporate' END,
       CHOOSE(c.i % 5 + 1, N'North', N'South', N'East', N'West', N'Central')
FROM #c AS c
CROSS APPLY (SELECT CHOOSE(c.i % 12 + 1, N'Ana', N'Marko', N'Elena', N'Stefan', N'Marija', N'Nikola',
                                         N'Ivana', N'Petar', N'Sara', N'Dario', N'Lena', N'Filip') AS fn,
                    CHOOSE((c.i / 12) % 12 + 1, N'Petrov', N'Nikolov', N'Ivanov', N'Stojanov', N'Jovanov', N'Trajkov',
                                                N'Georgiev', N'Dimitrov', N'Kostov', N'Angelov', N'Popov', N'Ristov') AS ln) AS n;

/* ------------------------- FactSales_Baseline ----------------------- */
IF OBJECT_ID('tempdb..#gen') IS NOT NULL DROP TABLE #gen;
CREATE TABLE #gen
(
    n int NOT NULL,
    r_date float NOT NULL, r_prod float NOT NULL, r_store float NOT NULL,
    r_cust float NOT NULL, r_qty  float NOT NULL, r_disc  float NOT NULL
);

WHILE @year <= 2025
BEGIN
    SET @start = DATEFROMPARTS(@year, 1, 1);
    SET @days  = DATEDIFF(DAY, @start, DATEFROMPARTS(@year + 1, 1, 1));

    TRUNCATE TABLE #gen;

    -- random numbers are materialised first so every column is drawn once per row
    INSERT INTO #gen (n, r_date, r_prod, r_store, r_cust, r_qty, r_disc)
    SELECT TOP (@PerYear)
           CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS int),
           RAND(CHECKSUM(NEWID())), RAND(CHECKSUM(NEWID())), RAND(CHECKSUM(NEWID())),
           RAND(CHECKSUM(NEWID())), RAND(CHECKSUM(NEWID())), RAND(CHECKSUM(NEWID()))
    FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b CROSS JOIN sys.all_objects AS c;

    INSERT INTO dbo.FactSales_Baseline WITH (TABLOCK)
           (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
    SELECT @nextKey + g.n - 1,
           CONVERT(int, CONVERT(char(8), DATEADD(DAY, CONVERT(int, FLOOR(g.r_date * @days)), @start), 112)),
           p.ProductKey,
           1 + CONVERT(int, FLOOR(g.r_store * @Stores)),
           1 + CONVERT(int, FLOOR(g.r_cust  * @Customers)),
           q.Qty,
           p.UnitPrice,
           d.Disc,
           CONVERT(decimal(12,2), q.Qty * p.UnitPrice * (1 - d.Disc / 100.0)),
           CONVERT(decimal(12,2), q.Qty * p.UnitCost)
    FROM #gen AS g
    CROSS APPLY (SELECT 1 + CONVERT(int, FLOOR(POWER(g.r_prod, 2) * @Products)) AS ProductKey) AS k   -- popularity skew
    JOIN dbo.DimProduct AS p ON p.ProductKey = k.ProductKey
    CROSS APPLY (SELECT CONVERT(smallint, 1 + FLOOR(POWER(g.r_qty, 3) * 5)) AS Qty) AS q
    CROSS APPLY (SELECT CONVERT(decimal(5,2),
                        CASE WHEN g.r_disc < 0.60 THEN 0
                             WHEN g.r_disc < 0.75 THEN 5
                             WHEN g.r_disc < 0.87 THEN 10
                             WHEN g.r_disc < 0.95 THEN 15
                             ELSE 20 END) AS Disc) AS d
    ORDER BY g.n;

    SET @nextKey += @PerYear;
    RAISERROR(N'Generated year %d (%d rows)', 0, 1, @year, @PerYear) WITH NOWAIT;
    SET @year += 1;
END

DROP TABLE #gen;
DROP TABLE #p;
DROP TABLE #c;

/* ------------------------- sanity check ----------------------------- */
SELECT COUNT_BIG(*)       AS FactRows,
       MIN(DateKey)       AS FirstDateKey,
       MAX(DateKey)       AS LastDateKey,
       SUM(SalesAmount)   AS TotalRevenue,
       AVG(SalesAmount)   AS AvgSale
FROM dbo.FactSales_Baseline;

SELECT (SELECT COUNT(*) FROM dbo.DimDate)     AS DimDate,
       (SELECT COUNT(*) FROM dbo.DimProduct)  AS DimProduct,
       (SELECT COUNT(*) FROM dbo.DimStore)    AS DimStore,
       (SELECT COUNT(*) FROM dbo.DimCustomer) AS DimCustomer;

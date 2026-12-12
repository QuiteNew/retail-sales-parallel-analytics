/* =====================================================================
   03_load_variants.sql
   Copies the generated sales into the two other physical designs so that
   all three tables hold IDENTICAL data:

       dbo.FactSales_Baseline     (already loaded by script 02)
       dbo.FactSales_Partitioned  <- loaded here, year by year
       dbo.FactSales_Columnstore  <- loaded here, year by year

   Then: foreign keys, full-scan statistics, and verification queries
   whose output goes into the report (row counts, partition layout, size).

   Run time: about 1-3 minutes. Run in ONE go.
   ===================================================================== */
USE RetailSalesDW;
SET NOCOUNT ON;

IF NOT EXISTS (SELECT 1 FROM dbo.FactSales_Baseline)
    THROW 50003, N'FactSales_Baseline is empty. Run 02_generate_data.sql first.', 1;

IF EXISTS (SELECT 1 FROM dbo.FactSales_Partitioned)
    THROW 50002, N'Variants already loaded. Re-run 01 and 02 to start from scratch.', 1;

DECLARE @y  int = 2022;
DECLARE @lo int;
DECLARE @hi int;

WHILE @y <= 2025
BEGIN
    SET @lo = @y * 10000 + 101;      -- yyyy0101
    SET @hi = @y * 10000 + 1231;     -- yyyy1231

    -- B) partitioned rowstore
    INSERT INTO dbo.FactSales_Partitioned WITH (TABLOCK)
           (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
    SELECT  SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount
    FROM dbo.FactSales_Baseline
    WHERE DateKey BETWEEN @lo AND @hi;

    -- C) partitioned columnstore (MAXDOP 1 = smaller memory grant, better compressed row groups)
    INSERT INTO dbo.FactSales_Columnstore WITH (TABLOCK)
           (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
    SELECT  SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount
    FROM dbo.FactSales_Baseline
    WHERE DateKey BETWEEN @lo AND @hi
    OPTION (MAXDOP 1);

    RAISERROR(N'Loaded year %d into both variants', 0, 1, @y) WITH NOWAIT;
    SET @y += 1;
END

-- close any open delta stores so all rows are in compressed column segments
ALTER INDEX CCI_FactSales_Columnstore ON dbo.FactSales_Columnstore
    REORGANIZE WITH (COMPRESS_ALL_ROW_GROUPS = ON);

/* ------------------------- referential integrity -------------------- */
ALTER TABLE dbo.FactSales_Baseline    WITH CHECK ADD CONSTRAINT FK_Base_Date     FOREIGN KEY (DateKey)     REFERENCES dbo.DimDate(DateKey);
ALTER TABLE dbo.FactSales_Baseline    WITH CHECK ADD CONSTRAINT FK_Base_Product  FOREIGN KEY (ProductKey)  REFERENCES dbo.DimProduct(ProductKey);
ALTER TABLE dbo.FactSales_Baseline    WITH CHECK ADD CONSTRAINT FK_Base_Store    FOREIGN KEY (StoreKey)    REFERENCES dbo.DimStore(StoreKey);
ALTER TABLE dbo.FactSales_Baseline    WITH CHECK ADD CONSTRAINT FK_Base_Customer FOREIGN KEY (CustomerKey) REFERENCES dbo.DimCustomer(CustomerKey);

ALTER TABLE dbo.FactSales_Partitioned WITH CHECK ADD CONSTRAINT FK_Part_Date     FOREIGN KEY (DateKey)     REFERENCES dbo.DimDate(DateKey);
ALTER TABLE dbo.FactSales_Partitioned WITH CHECK ADD CONSTRAINT FK_Part_Product  FOREIGN KEY (ProductKey)  REFERENCES dbo.DimProduct(ProductKey);
ALTER TABLE dbo.FactSales_Partitioned WITH CHECK ADD CONSTRAINT FK_Part_Store    FOREIGN KEY (StoreKey)    REFERENCES dbo.DimStore(StoreKey);
ALTER TABLE dbo.FactSales_Partitioned WITH CHECK ADD CONSTRAINT FK_Part_Customer FOREIGN KEY (CustomerKey) REFERENCES dbo.DimCustomer(CustomerKey);

ALTER TABLE dbo.FactSales_Columnstore WITH CHECK ADD CONSTRAINT FK_Col_Date      FOREIGN KEY (DateKey)     REFERENCES dbo.DimDate(DateKey);
ALTER TABLE dbo.FactSales_Columnstore WITH CHECK ADD CONSTRAINT FK_Col_Product   FOREIGN KEY (ProductKey)  REFERENCES dbo.DimProduct(ProductKey);
ALTER TABLE dbo.FactSales_Columnstore WITH CHECK ADD CONSTRAINT FK_Col_Store     FOREIGN KEY (StoreKey)    REFERENCES dbo.DimStore(StoreKey);
ALTER TABLE dbo.FactSales_Columnstore WITH CHECK ADD CONSTRAINT FK_Col_Customer  FOREIGN KEY (CustomerKey) REFERENCES dbo.DimCustomer(CustomerKey);

/* ------------------------- statistics ------------------------------- */
UPDATE STATISTICS dbo.FactSales_Baseline    WITH FULLSCAN;
UPDATE STATISTICS dbo.FactSales_Partitioned WITH FULLSCAN;
UPDATE STATISTICS dbo.FactSales_Columnstore WITH FULLSCAN;
UPDATE STATISTICS dbo.DimDate     WITH FULLSCAN;
UPDATE STATISTICS dbo.DimProduct  WITH FULLSCAN;
UPDATE STATISTICS dbo.DimStore    WITH FULLSCAN;
UPDATE STATISTICS dbo.DimCustomer WITH FULLSCAN;

/* =====================================================================
   VERIFICATION  (copy these result grids into the report)
   ===================================================================== */

-- V1. All three tables must contain identical data
SELECT N'A: Baseline'    AS Design, COUNT_BIG(*) AS TotalRows, SUM(SalesAmount) AS TotalRevenue, SUM(CAST(Quantity AS bigint)) AS TotalUnits FROM dbo.FactSales_Baseline
UNION ALL
SELECT N'B: Partitioned',          COUNT_BIG(*),        SUM(SalesAmount),                 SUM(CAST(Quantity AS bigint))                 FROM dbo.FactSales_Partitioned
UNION ALL
SELECT N'C: Columnstore',          COUNT_BIG(*),        SUM(SalesAmount),                 SUM(CAST(Quantity AS bigint))                 FROM dbo.FactSales_Columnstore;

-- V2. How the partitioned table is spread over partitions and filegroups
SELECT p.partition_number AS PartitionNo,
       fg.name            AS [FileGroup],
       prv.value          AS UpperBoundExclusive,
       p.rows             AS [Rows]
FROM sys.partitions AS p
JOIN sys.indexes AS i              ON i.object_id = p.object_id AND i.index_id = p.index_id
JOIN sys.partition_schemes AS ps   ON ps.data_space_id = i.data_space_id
JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id AND dds.destination_id = p.partition_number
JOIN sys.filegroups AS fg          ON fg.data_space_id = dds.data_space_id
JOIN sys.partition_functions AS pf ON pf.function_id = ps.function_id
LEFT JOIN sys.partition_range_values AS prv ON prv.function_id = pf.function_id AND prv.boundary_id = p.partition_number
WHERE p.object_id = OBJECT_ID(N'dbo.FactSales_Partitioned') AND i.index_id = 1
ORDER BY p.partition_number;

-- V3. Storage size of the three designs (columnstore compression)
SELECT o.name AS TableName,
       CAST(SUM(ps.used_page_count) * 8.0 / 1024 AS decimal(12,1)) AS UsedMB
FROM sys.dm_db_partition_stats AS ps
JOIN sys.objects AS o ON o.object_id = ps.object_id
WHERE o.name LIKE N'FactSales[_]%'
GROUP BY o.name
ORDER BY o.name;

-- V4. Column segments of the columnstore table
SELECT partition_number AS PartitionNo, state_desc AS RowGroupState,
       COUNT(*) AS RowGroups, SUM(total_rows) AS TotalRows
FROM sys.dm_db_column_store_row_group_physical_stats
WHERE object_id = OBJECT_ID(N'dbo.FactSales_Columnstore')
GROUP BY partition_number, state_desc
ORDER BY partition_number, state_desc;

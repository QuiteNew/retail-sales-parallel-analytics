/* =====================================================================
   01_create_database.sql
   Creates: database RetailSalesDW, 5 filegroups (one per year partition),
            4 dimension tables, partition function + scheme, and the
            three fact tables used in the experiment:

              A) dbo.FactSales_Baseline     - rowstore, NOT partitioned
              B) dbo.FactSales_Partitioned  - rowstore, partitioned by year
              C) dbo.FactSales_Columnstore  - clustered columnstore, partitioned

   Safe to re-run: it DROPS and recreates RetailSalesDW.
   Run time: a few seconds.
   ===================================================================== */
USE master;
GO

IF DB_ID(N'RetailSalesDW') IS NOT NULL
BEGIN
    ALTER DATABASE RetailSalesDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE RetailSalesDW;
END
GO

CREATE DATABASE RetailSalesDW;
GO

-- Simple recovery keeps the transaction log small during the bulk loads.
ALTER DATABASE RetailSalesDW SET RECOVERY SIMPLE;
GO

/* ---------------------------------------------------------------------
   Filegroups: one per year partition (data organisation / storage layout)
   Files are created next to the instance's default data files.
   In production each filegroup would sit on a different disk or volume.
   --------------------------------------------------------------------- */
DECLARE @path nvarchar(260) =
    CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath'));

IF @path IS NULL
    SELECT @path = LEFT(physical_name,
                        LEN(physical_name) - CHARINDEX(N'\', REVERSE(physical_name)) + 1)
    FROM master.sys.database_files
    WHERE file_id = 1;

DECLARE @sql nvarchar(max) = N'';

SELECT @sql += N'ALTER DATABASE RetailSalesDW ADD FILEGROUP ' + QUOTENAME(v.fg) + N'; '
             + N'ALTER DATABASE RetailSalesDW ADD FILE (NAME = ' + QUOTENAME(v.fg, '''')
             + N', FILENAME = ''' + REPLACE(@path, '''', '''''') + v.fg + N'.ndf'''
             + N', SIZE = 64MB, FILEGROWTH = 128MB) TO FILEGROUP ' + QUOTENAME(v.fg) + N'; '
FROM (VALUES (N'FG_Sales_2022'), (N'FG_Sales_2023'), (N'FG_Sales_2024'),
             (N'FG_Sales_2025'), (N'FG_Sales_Future')) AS v(fg);

EXEC sys.sp_executesql @sql;
GO

USE RetailSalesDW;
GO

/* ---------------------------------------------------------------------
   Dimension tables (small, not partitioned, replicated "everywhere" in a
   real shared-nothing cluster)
   --------------------------------------------------------------------- */
CREATE TABLE dbo.DimDate
(
    DateKey      int          NOT NULL,          -- yyyymmdd
    FullDate     date         NOT NULL,
    [Year]       smallint     NOT NULL,
    [Quarter]    tinyint      NOT NULL,
    [Month]      tinyint      NOT NULL,
    MonthName    nvarchar(20) NOT NULL,
    DayOfMonth   tinyint      NOT NULL,
    DayOfWeek    tinyint      NOT NULL,          -- 1 = Monday
    IsWeekend    bit          NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY CLUSTERED (DateKey)
);

CREATE TABLE dbo.DimProduct
(
    ProductKey   int           NOT NULL,
    ProductName  nvarchar(100) NOT NULL,
    Category     nvarchar(50)  NOT NULL,
    Brand        nvarchar(50)  NOT NULL,
    UnitPrice    decimal(10,2) NOT NULL,
    UnitCost     decimal(10,2) NOT NULL,
    CONSTRAINT PK_DimProduct PRIMARY KEY CLUSTERED (ProductKey)
);

CREATE TABLE dbo.DimStore
(
    StoreKey     int           NOT NULL,
    StoreName    nvarchar(100) NOT NULL,
    City         nvarchar(50)  NOT NULL,
    Region       nvarchar(30)  NOT NULL,
    StoreType    nvarchar(30)  NOT NULL,
    CONSTRAINT PK_DimStore PRIMARY KEY CLUSTERED (StoreKey)
);

CREATE TABLE dbo.DimCustomer
(
    CustomerKey  int           NOT NULL,
    FirstName    nvarchar(50)  NOT NULL,
    LastName     nvarchar(50)  NOT NULL,
    Email        nvarchar(120) NOT NULL,         -- PII: masked in 08_security_recovery.sql
    Segment      nvarchar(30)  NOT NULL,
    Region       nvarchar(30)  NOT NULL,
    CONSTRAINT PK_DimCustomer PRIMARY KEY CLUSTERED (CustomerKey)
);
GO

/* ---------------------------------------------------------------------
   Partitioning: RANGE RIGHT on DateKey (yyyymmdd), one partition per year
       P1: DateKey <  20230101  (2022)      -> FG_Sales_2022
       P2: 20230101 .. 20231231 (2023)      -> FG_Sales_2023
       P3: 2024                              -> FG_Sales_2024
       P4: 2025                              -> FG_Sales_2025
       P5: DateKey >= 20260101 (next year)  -> FG_Sales_Future (pre-created, empty)
   --------------------------------------------------------------------- */
CREATE PARTITION FUNCTION pf_SalesByYear (int)
AS RANGE RIGHT FOR VALUES (20230101, 20240101, 20250101, 20260101);

CREATE PARTITION SCHEME ps_SalesByYear
AS PARTITION pf_SalesByYear
TO (FG_Sales_2022, FG_Sales_2023, FG_Sales_2024, FG_Sales_2025, FG_Sales_Future);
GO

/* ---------------------------------------------------------------------
   A) BASELINE - the "traditional" design: one rowstore table,
      clustered on the surrogate key, no partitioning, one filegroup.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.FactSales_Baseline
(
    SalesKey     bigint        NOT NULL,
    DateKey      int           NOT NULL,
    ProductKey   int           NOT NULL,
    StoreKey     int           NOT NULL,
    CustomerKey  int           NOT NULL,
    Quantity     smallint      NOT NULL,
    UnitPrice    decimal(10,2) NOT NULL,
    DiscountPct  decimal(5,2)  NOT NULL,
    SalesAmount  decimal(12,2) NOT NULL,
    CostAmount   decimal(12,2) NOT NULL,
    CONSTRAINT PK_FactSales_Baseline PRIMARY KEY CLUSTERED (SalesKey)
) ON [PRIMARY];

/* ---------------------------------------------------------------------
   B) PARTITIONED ROWSTORE - same columns, clustered on (DateKey, SalesKey)
      and partitioned by year across 5 filegroups.
      The partitioning column must be part of the clustered key.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.FactSales_Partitioned
(
    SalesKey     bigint        NOT NULL,
    DateKey      int           NOT NULL,
    ProductKey   int           NOT NULL,
    StoreKey     int           NOT NULL,
    CustomerKey  int           NOT NULL,
    Quantity     smallint      NOT NULL,
    UnitPrice    decimal(10,2) NOT NULL,
    DiscountPct  decimal(5,2)  NOT NULL,
    SalesAmount  decimal(12,2) NOT NULL,
    CostAmount   decimal(12,2) NOT NULL,
    CONSTRAINT PK_FactSales_Partitioned PRIMARY KEY CLUSTERED (DateKey, SalesKey)
) ON ps_SalesByYear (DateKey);

/* ---------------------------------------------------------------------
   C) PARTITIONED COLUMNSTORE - same columns, stored column-wise and
      compressed, partitioned by year the same way as B.
   --------------------------------------------------------------------- */
CREATE TABLE dbo.FactSales_Columnstore
(
    SalesKey     bigint        NOT NULL,
    DateKey      int           NOT NULL,
    ProductKey   int           NOT NULL,
    StoreKey     int           NOT NULL,
    CustomerKey  int           NOT NULL,
    Quantity     smallint      NOT NULL,
    UnitPrice    decimal(10,2) NOT NULL,
    DiscountPct  decimal(5,2)  NOT NULL,
    SalesAmount  decimal(12,2) NOT NULL,
    CostAmount   decimal(12,2) NOT NULL
) ON ps_SalesByYear (DateKey);          -- table and index must share the partition scheme

CREATE CLUSTERED COLUMNSTORE INDEX CCI_FactSales_Columnstore
    ON dbo.FactSales_Columnstore
    ON ps_SalesByYear (DateKey);
GO

-- Quick confirmation of what was created
SELECT name AS FileGroupName FROM sys.filegroups ORDER BY data_space_id;
SELECT t.name AS TableName, i.type_desc AS IndexType, ds.name AS StoredOn
FROM sys.tables t
JOIN sys.indexes i      ON i.object_id = t.object_id AND i.index_id IN (0,1)
JOIN sys.data_spaces ds ON ds.data_space_id = i.data_space_id
ORDER BY t.name;
GO

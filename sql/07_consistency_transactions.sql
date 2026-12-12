/* =====================================================================
   07_consistency_transactions.sql
   Transaction and consistency model, with runnable demonstrations.

   Part A  Atomicity: a failed multi-statement transaction leaves no trace
   Part B  Durability/consistency of a committed change
   Part C  Isolation: readers vs. writers (blocking, dirty read, snapshot)
           -> needs TWO query windows in SSMS (Session 1 and Session 2)
   Part D  Cleanup

   Model (for the report): SQL Server is a single-node ACID system.
     Atomicity   - transaction log + rollback
     Consistency - constraints (PK, FK) are checked inside the transaction
     Isolation   - READ COMMITTED (default, uses locks) or SNAPSHOT
                   (row versioning: readers do not block writers)
     Durability  - committed log records are hardened to disk (write-ahead log)
   ===================================================================== */
USE RetailSalesDW;
GO

/* ===================== PART A: atomicity ============================== */
-- Two inserts in ONE transaction. The second violates the foreign key
-- (ProductKey 999999 does not exist), so BOTH must be undone.
DECLARE @before bigint = (SELECT COUNT_BIG(*) FROM dbo.FactSales_Partitioned);

BEGIN TRY
    BEGIN TRANSACTION;

        INSERT INTO dbo.FactSales_Partitioned
               (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
        VALUES (900000001, 20250615, 1, 1, 1, 2, 10.00, 0, 20.00, 12.00);       -- valid

        INSERT INTO dbo.FactSales_Partitioned
               (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
        VALUES (900000002, 20250615, 999999, 1, 1, 1, 10.00, 0, 10.00, 6.00);  -- invalid FK

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'Transaction rolled back: ' + ERROR_MESSAGE();
END CATCH;

SELECT @before AS RowsBefore,
       (SELECT COUNT_BIG(*) FROM dbo.FactSales_Partitioned) AS RowsAfter,
       (SELECT COUNT_BIG(*) FROM dbo.FactSales_Partitioned WHERE SalesKey = 900000001) AS ValidRowSurvived;
-- Expected: RowsBefore = RowsAfter and ValidRowSurvived = 0  (all-or-nothing)
GO

/* ===================== PART B: successful commit ===================== */
BEGIN TRANSACTION;
    INSERT INTO dbo.FactSales_Partitioned
           (SalesKey, DateKey, ProductKey, StoreKey, CustomerKey, Quantity, UnitPrice, DiscountPct, SalesAmount, CostAmount)
    VALUES (900000003, 20250615, 1, 1, 1, 1, 10.00, 0, 10.00, 6.00);
COMMIT TRANSACTION;

SELECT SalesKey, DateKey, SalesAmount
FROM dbo.FactSales_Partitioned
WHERE SalesKey = 900000003;                 -- committed row is visible

-- remove the demo row again (so benchmark data stays identical in all designs)
DELETE FROM dbo.FactSales_Partitioned WHERE SalesKey = 900000003;
GO

/* ===================== PART C: isolation (two windows) ================ */
-- One-time setup: allow SNAPSHOT isolation (row versioning in tempdb)
ALTER DATABASE RetailSalesDW SET ALLOW_SNAPSHOT_ISOLATION ON;
GO

/* ---------- SESSION 1 (window 1): a writer that has not committed ------
   Run this and DO NOT run COMMIT/ROLLBACK yet.

BEGIN TRANSACTION;
    UPDATE dbo.DimProduct SET UnitPrice = UnitPrice * 1.10 WHERE ProductKey = 1;
    SELECT ProductKey, UnitPrice AS PriceInsideTransaction FROM dbo.DimProduct WHERE ProductKey = 1;
-- (leave the transaction open)
*/

/* ---------- SESSION 2 (window 2): three kinds of readers ---------------

-- C1. Default READ COMMITTED: the reader is BLOCKED by the writer's lock.
--     The query keeps "Executing..." until Session 1 commits or rolls back.
--     (Take a screenshot, then press Cancel in this window.)
SELECT ProductKey, UnitPrice FROM dbo.DimProduct WHERE ProductKey = 1;

-- C2. READ UNCOMMITTED: not blocked, but sees the UNCOMMITTED price
--     (a "dirty read" - this value may disappear on rollback).
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SELECT ProductKey, UnitPrice AS DirtyReadPrice FROM dbo.DimProduct WHERE ProductKey = 1;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;

-- C3. SNAPSHOT: not blocked AND sees only the last COMMITTED price.
--     This is why analytical queries can run while data is being loaded.
SET TRANSACTION ISOLATION LEVEL SNAPSHOT;
BEGIN TRANSACTION;
    SELECT ProductKey, UnitPrice AS SnapshotPrice FROM dbo.DimProduct WHERE ProductKey = 1;
COMMIT TRANSACTION;
SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
*/

/* ---------- SESSION 1 again: undo the change ---------------------------
ROLLBACK TRANSACTION;
SELECT ProductKey, UnitPrice FROM dbo.DimProduct WHERE ProductKey = 1;   -- original price is back
*/

/* ===================== PART D: cleanup ================================ */
-- Make sure no demo transaction is left open in this window.
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
GO

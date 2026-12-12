/* =====================================================================
   09_recovery_drill.sql   (OPTIONAL - run only AFTER 08 Part B succeeded)

   Simulates an accident and recovers from the backup:
     1. count rows in January 2025
     2. delete them (the "accident")
     3. restore the whole database from RetailSalesDW_full.bak
     4. count again -> the rows are back

   Needs the backup made in 08_security_recovery.sql (Part B).
   Run in ONE go. It takes about 1-3 minutes. Take screenshots of the
   Results / Messages tabs for the report.
   WARNING: step 3 replaces the database with the backup. Any changes
   made after the backup (for example benchmark results) are lost, so run
   this AFTER you have exported your benchmark numbers (05 script, R7).
   ===================================================================== */
USE RetailSalesDW;
SET NOCOUNT ON;

DECLARE @dir nvarchar(260);
EXEC master.dbo.xp_instance_regread
     N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer',
     N'BackupDirectory', @dir OUTPUT;
IF @dir IS NULL SET @dir = CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath'));

DECLARE @file nvarchar(400) =
    @dir + CASE WHEN RIGHT(@dir, 1) = N'\' THEN N'' ELSE N'\' END + N'RetailSalesDW_full.bak';

-- 0. the backup must be readable, otherwise stop now
RESTORE VERIFYONLY FROM DISK = @file WITH CHECKSUM;

-- 1. before
DECLARE @before bigint =
    (SELECT COUNT_BIG(*) FROM dbo.FactSales_Partitioned WHERE DateKey BETWEEN 20250101 AND 20250131);
SELECT N'1. January 2025 rows BEFORE accident' AS Step, @before AS [Rows];

-- 2. the accident
DELETE FROM dbo.FactSales_Partitioned WHERE DateKey BETWEEN 20250101 AND 20250131;
SELECT N'2. January 2025 rows AFTER accident' AS Step,
       (SELECT COUNT_BIG(*) FROM dbo.FactSales_Partitioned WHERE DateKey BETWEEN 20250101 AND 20250131) AS [Rows];

-- 3. recovery (restore over the existing database, same file locations)
USE master;
ALTER DATABASE RetailSalesDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
RESTORE DATABASE RetailSalesDW FROM DISK = @file WITH REPLACE, RECOVERY, STATS = 20;
ALTER DATABASE RetailSalesDW SET MULTI_USER;

-- 4. after recovery
SELECT N'4. January 2025 rows AFTER restore' AS Step,
       (SELECT COUNT_BIG(*) FROM RetailSalesDW.dbo.FactSales_Partitioned
        WHERE DateKey BETWEEN 20250101 AND 20250131) AS [Rows];

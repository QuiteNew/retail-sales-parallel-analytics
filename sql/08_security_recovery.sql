/* =====================================================================
   08_security_recovery.sql
   Part A  Security : roles, least privilege, dynamic data masking of PII
   Part B  Recovery : full backup + verification (fault tolerance)

   Run Part A and Part B as separate selections (select, F5).
   The recovery drill (delete data, restore, compare) is in 09_recovery_drill.sql
   ===================================================================== */
USE RetailSalesDW;
GO

/* =====================================================================
   PART A - SECURITY
   ===================================================================== */

-- A1. Roles (least privilege)
IF DATABASE_PRINCIPAL_ID(N'AnalystRole') IS NULL CREATE ROLE AnalystRole;
IF DATABASE_PRINCIPAL_ID(N'EtlRole')     IS NULL CREATE ROLE EtlRole;
GO

GRANT SELECT ON SCHEMA::dbo TO AnalystRole;                              -- analysts: read only
GRANT SELECT, INSERT, UPDATE, DELETE ON SCHEMA::dbo TO EtlRole;          -- data loading process
GRANT UNMASK TO EtlRole;                                                 -- ETL may see real PII
GO

-- A2. Dynamic data masking of personal data (customer e-mail and last name)
IF NOT EXISTS (SELECT 1 FROM sys.masked_columns
               WHERE object_id = OBJECT_ID(N'dbo.DimCustomer') AND name = N'Email')
    ALTER TABLE dbo.DimCustomer ALTER COLUMN Email ADD MASKED WITH (FUNCTION = 'email()');

IF NOT EXISTS (SELECT 1 FROM sys.masked_columns
               WHERE object_id = OBJECT_ID(N'dbo.DimCustomer') AND name = N'LastName')
    ALTER TABLE dbo.DimCustomer ALTER COLUMN LastName ADD MASKED WITH (FUNCTION = 'partial(1,"XXXX",0)');
GO

-- A3. Two demo users without a login (they exist only to test permissions)
IF DATABASE_PRINCIPAL_ID(N'analyst_demo') IS NULL CREATE USER analyst_demo WITHOUT LOGIN;
IF DATABASE_PRINCIPAL_ID(N'etl_demo')     IS NULL CREATE USER etl_demo     WITHOUT LOGIN;
ALTER ROLE AnalystRole ADD MEMBER analyst_demo;
ALTER ROLE EtlRole     ADD MEMBER etl_demo;
GO

-- A4. Test as the analyst: PII is masked, writing is denied
EXECUTE AS USER = N'analyst_demo';
    SELECT USER_NAME() AS RunningAs;
    SELECT TOP (5) CustomerKey, FirstName, LastName, Email FROM dbo.DimCustomer;   -- masked values

    BEGIN TRY
        UPDATE dbo.DimProduct SET UnitPrice = 0 WHERE ProductKey = 1;              -- must fail
    END TRY
    BEGIN CATCH
        PRINT N'Denied as expected: ' + ERROR_MESSAGE();
    END CATCH;
REVERT;
GO

-- A5. Test as the ETL user: sees the real values
EXECUTE AS USER = N'etl_demo';
    SELECT USER_NAME() AS RunningAs;
    SELECT TOP (5) CustomerKey, FirstName, LastName, Email FROM dbo.DimCustomer;   -- real values
REVERT;
GO

-- A6. Evidence for the report: which columns are masked
SELECT OBJECT_NAME(object_id) AS TableName, name AS ColumnName, masking_function
FROM sys.masked_columns;
GO

/* =====================================================================
   PART B - FAULT TOLERANCE: BACKUP AND VERIFICATION
   The backup file is written to the instance's default backup folder.
   (SQL Server Express cannot create compressed backups, so the file is
   about as large as the database. Delete it after the project.)
   ===================================================================== */
DECLARE @dir nvarchar(260);
EXEC master.dbo.xp_instance_regread
     N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer',
     N'BackupDirectory', @dir OUTPUT;

IF @dir IS NULL
    SET @dir = CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath'));

DECLARE @file nvarchar(400) =
    @dir + CASE WHEN RIGHT(@dir, 1) = N'\' THEN N'' ELSE N'\' END + N'RetailSalesDW_full.bak';

PRINT N'Backup file: ' + @file;

BACKUP DATABASE RetailSalesDW
    TO DISK = @file
    WITH INIT, CHECKSUM, STATS = 20, NAME = N'RetailSalesDW full backup';

RESTORE VERIFYONLY FROM DISK = @file WITH CHECKSUM;     -- "The backup set on file 1 is valid."

RESTORE HEADERONLY FROM DISK = @file;                   -- backup time, size, recovery model
GO

-- Integrity check of the live database (detects page corruption)
DBCC CHECKDB (RetailSalesDW) WITH NO_INFOMSGS;
GO

/* Notes for the report (recovery / fault tolerance)
   - Recovery model is SIMPLE here (fine for a coursework warehouse that is reloaded from source);
     production warehouses with continuous loads use FULL + log backups for point-in-time recovery.
   - Because every year lives in its own filegroup, old years can be set READ_ONLY and backed up
     once (filegroup backup), so the nightly backup only has to cover the current year.
   - A real fault-tolerant deployment adds replicas (Always On availability groups, log shipping)
     which require Standard/Enterprise edition and several servers - discussed in the report, not built. */

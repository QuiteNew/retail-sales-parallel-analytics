/* =====================================================================
   00_check_environment.sql
   Project : Parallel Query Processing and Data Partitioning for
             Large-Scale Retail Sales Analytics (SQL Server)
   Course  : Databases 2 - UACS Skopje
   Purpose : Run this FIRST. It tells you which SQL Server edition and
             version you have and which limits apply to the experiments.
             Copy the output into the report (section "Test environment").
   ===================================================================== */

SELECT
    @@SERVERNAME                                   AS ServerName,
    CAST(SERVERPROPERTY('Edition')        AS nvarchar(128)) AS Edition,
    CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(128)) AS ProductVersion,
    CAST(SERVERPROPERTY('ProductLevel')   AS nvarchar(128)) AS ProductLevel;

SELECT @@VERSION AS FullVersionString;

-- Hardware that SQL Server can see (cpu_count = logical CPUs visible to the OS)
SELECT
    cpu_count                                      AS LogicalCpus,
    hyperthread_ratio                              AS HyperthreadRatio,
    scheduler_count                                AS SchedulersInUse,
    CAST(physical_memory_kb / 1024 AS int)         AS PhysicalMemoryMB
FROM sys.dm_os_sys_info;

-- Parallelism-related server settings
SELECT name, value AS ConfiguredValue, value_in_use AS ValueInUse
FROM sys.configurations
WHERE name IN (N'max degree of parallelism',
               N'cost threshold for parallelism',
               N'max server memory (MB)');

/* ---------------------------------------------------------------------
   HOW TO READ THE RESULT
   - Edition contains "Express"  -> engine uses at most 4 cores, buffer
     pool is limited to 1,410 MB, and a database is limited to 10 GB
     (SQL Server 2025 raised the Express limit to 50 GB).
     Benchmark at MAXDOP 1, 2 and 4 (the script already does this).
   - Edition contains "Developer" or "Enterprise" -> no such limits.
     You can add MAXDOP 8 in 04_benchmark_run.sql (see the @dops list).
   - ProductVersion must start with 13 (SQL Server 2016) or higher.
     Table partitioning and columnstore indexes are available in all
     editions only from SQL Server 2016 SP1 onwards.
   --------------------------------------------------------------------- */

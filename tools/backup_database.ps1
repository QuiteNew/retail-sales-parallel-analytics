<#  backup_database.ps1  (started by backup_all.cmd)
    Full backup of the project database RetailSalesDW into backups\,
    verified with RESTORE VERIFYONLY, plus restore instructions, zipped
    into backups\RetailSalesDW_backup.zip for submission.
#>
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Out  = Join-Path $Root 'backups'
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$Log  = Join-Path $Out 'backup_log.txt'
if (Test-Path $Log) { Remove-Item $Log -Force }
function Say([string]$m) { $l = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m; Write-Host $l; [System.IO.File]::AppendAllText($Log, $l + "`r`n", $Utf8) }

$Server = 'localhost'
$override = Join-Path $PSScriptRoot 'server.txt'
if (Test-Path $override) { $Server = (Get-Content $override | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1).Trim() }

function Open-Conn {
    $c = New-Object System.Data.SqlClient.SqlConnection("Server=$Server;Database=master;Integrated Security=SSPI;Pooling=false;TrustServerCertificate=True;Application Name=RetailBackup")
    $c.add_InfoMessage([System.Data.SqlClient.SqlInfoMessageEventHandler]{ param($s, $e) foreach ($er in $e.Errors) { Say ('   ' + $er.Message) } })
    $c.Open(); return $c
}
function Query($c, [string]$sql) {
    $cmd = $c.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 0
    $t = New-Object System.Data.DataTable
    $r = $cmd.ExecuteReader(); $t.Load($r); $r.Close()
    return ,$t
}
function Exec($c, [string]$sql) {
    $cmd = $c.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 0
    [void]$cmd.ExecuteNonQuery()
}

try {
    $c = Open-Conn
    Say "connected to $Server"
    $db = (Query $c "SELECT name FROM sys.databases WHERE name = N'RetailSalesDW'").Rows.Count
    if ($db -eq 0) { throw 'Database RetailSalesDW not found. Run run_all.cmd first.' }

    # let the SQL Server service account write into backups\ (it is not the Windows user)
    $acct = (Query $c "SELECT service_account FROM sys.dm_server_services WHERE servicename LIKE N'SQL Server (%'").Rows[0].service_account
    Say "SQL Server service account: $acct"
    & icacls $Out /grant ("{0}:(OI)(CI)M" -f $acct) | Out-Null
    Say 'gave the service account write access to backups\'

    $stamp = Get-Date -Format 'yyyy-MM-dd'
    $bak   = Join-Path $Out ("RetailSalesDW_full_$stamp.bak")
    if (Test-Path $bak) { Remove-Item $bak -Force }
    $q = $bak.Replace("'", "''")
    Say 'backing up RetailSalesDW (full, compressed, with checksum)...'
    Exec $c "BACKUP DATABASE RetailSalesDW TO DISK = N'$q' WITH INIT, FORMAT, CHECKSUM, COMPRESSION, STATS = 20, NAME = N'RetailSalesDW full backup';"
    Say 'verifying...'
    Exec $c "RESTORE VERIFYONLY FROM DISK = N'$q' WITH CHECKSUM;"
    $files = Query $c "RESTORE FILELISTONLY FROM DISK = N'$q';"
    $hdr   = (Query $c "RESTORE HEADERONLY FROM DISK = N'$q';").Rows[0]
    $ver   = (Query $c "SELECT CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(50)) AS v, CAST(SERVERPROPERTY('Edition') AS nvarchar(100)) AS e").Rows[0]
    $c.Close()

    # restore instructions for the reader
    $bakName = Split-Path $bak -Leaf
    $moves = ($files.Rows | ForEach-Object { "    MOVE N'" + $_.LogicalName + "' TO N'C:\SQLData\" + (Split-Path $_.PhysicalName -Leaf) + "'" }) -join ",`r`n"
    $guide = @"
RetailSalesDW - full database backup
Project : Parallel Query Processing and Data Partitioning for Large-Scale Retail Sales Analytics
Course  : Databases 2, UACS Skopje
Team    : Ivo Sardzsoski Teovski, Dimitar Petrov, Konstantin Pandilovski

File           : $bakName
Taken on       : $($hdr.BackupFinishDate)
Source server  : SQL Server $($ver.v) ($($ver.e))
Needs          : SQL Server 2025 (version 17.x) or newer to restore
Contents       : star schema (DimDate, DimProduct, DimStore, DimCustomer), three fact
                 tables with 5,000,000 rows each (baseline, partitioned by year,
                 partitioned columnstore), benchmark results, roles and masking.
Verified       : RESTORE VERIFYONLY WITH CHECKSUM - the backup set is valid.

HOW TO RESTORE (SSMS, as administrator of the instance)
1. Copy $bakName to a folder the SQL Server service can read,
   for example the instance's Backup folder.
2. Easiest: Object Explorer > Databases > right-click > Restore Database...
   > Device > select the file > OK.
3. Or run (create C:\SQLData first, or change the paths):

RESTORE DATABASE RetailSalesDW
FROM DISK = N'C:\SQLData\$bakName'
WITH
$moves,
    RECOVERY, STATS = 10;

The database has six data/log files because each year partition has its own filegroup.
Then run sql\05_benchmark_results.sql from the repository to see the stored results.
"@
    $guidePath = Join-Path $Out 'RESTORE_INSTRUCTIONS.txt'
    [System.IO.File]::WriteAllText($guidePath, $guide, $Utf8)

    $zip = Join-Path $Out 'RetailSalesDW_backup.zip'
    if (Test-Path $zip) { Remove-Item $zip -Force }
    Say 'zipping...'
    Compress-Archive -Path $bak, $guidePath -DestinationPath $zip -CompressionLevel Optimal
    $mb = [math]::Round((Get-Item $bak).Length / 1MB, 1); $zmb = [math]::Round((Get-Item $zip).Length / 1MB, 1)
    Say "backup file: $bakName ($mb MB)"
    Say "zip for Moodle: backups\RetailSalesDW_backup.zip ($zmb MB)"
    Say 'DONE'
} catch {
    Say ('FAILED: ' + $_.Exception.Message)
}

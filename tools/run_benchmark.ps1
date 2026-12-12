<#  run_benchmark.ps1
    Runs the project's SQL scripts in order against the local SQL Server and
    writes everything they print into results\ (text + CSV) and the actual
    execution plans of script 06 into plans\.
    Start it with run_all.cmd in the repo root (double-click).
    Which scripts run is set in tools\run_config.txt.
    To force a server name, put it in tools\server.txt (e.g. .\SQLEXPRESS).
#>
$ErrorActionPreference = 'Stop'
$Root    = Split-Path -Parent $PSScriptRoot
$SqlDir  = Join-Path $Root 'sql'
$ResDir  = Join-Path $Root 'results'
$CsvDir  = Join-Path $ResDir 'csv'
$PlanDir = Join-Path $Root 'plans'
New-Item -ItemType Directory -Force -Path $ResDir, $CsvDir, $PlanDir | Out-Null
$Utf8    = New-Object System.Text.UTF8Encoding($false)
$Inv     = [System.Globalization.CultureInfo]::InvariantCulture
$Status  = Join-Path $ResDir 'run_status.txt'
$Done    = Join-Path $ResDir 'DONE.txt'
if (Test-Path $Done) { Remove-Item $Done -Force }
if (Test-Path $Status) { Remove-Item $Status -Force }   # each run starts a fresh progress log
$script:LogFile = $Status

function Write-Status([string]$m) {
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $m
    Write-Host $line
    [System.IO.File]::AppendAllText($Status, $line + "`r`n", $Utf8)
}
function Write-Log([string]$m) {
    [System.IO.File]::AppendAllText($script:LogFile, $m + "`r`n", $Utf8)
}

# keep the PC awake while the benchmark runs
try {
    Add-Type -Namespace Win32 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction SilentlyContinue
    [Win32.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null   # ES_CONTINUOUS | ES_SYSTEM_REQUIRED
} catch { }

Write-Status '=== new run ==='

# ---------------- environment (for the report's test-environment table) ----
$envFile = Join-Path $ResDir 'environment_windows.txt'
$sb = New-Object System.Text.StringBuilder
try {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $cs  = Get-CimInstance Win32_ComputerSystem
    $os  = Get-CimInstance Win32_OperatingSystem
    [void]$sb.AppendLine('CPU            : ' + $cpu.Name.Trim())
    [void]$sb.AppendLine('Cores/Threads  : ' + $cpu.NumberOfCores + ' cores / ' + $cpu.NumberOfLogicalProcessors + ' logical processors')
    [void]$sb.AppendLine('RAM            : ' + [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) + ' GB')
    [void]$sb.AppendLine('OS             : ' + $os.Caption + ' ' + $os.Version)
    try {
        $disk = Get-PhysicalDisk | Select-Object -First 1 FriendlyName, MediaType, BusType
        [void]$sb.AppendLine('Disk           : ' + $disk.FriendlyName + ' (' + $disk.MediaType + ', ' + $disk.BusType + ')')
    } catch { }
    try { [void]$sb.AppendLine('Power plan     : ' + ((powercfg /getactivescheme) -join ' ')) } catch { }
} catch { [void]$sb.AppendLine('environment query failed: ' + $_.Exception.Message) }

# ---------------- find the SQL Server instance --------------------------------
$candidates = @()
$override = Join-Path $PSScriptRoot 'server.txt'
if (Test-Path $override) { $candidates += (Get-Content $override | Where-Object { $_.Trim() -ne '' } | Select-Object -First 1).Trim() }
$svcs = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'MSSQLSERVER' -or $_.Name -like 'MSSQL$*' })
foreach ($s in $svcs) {
    [void]$sb.AppendLine('SQL service    : ' + $s.Name + ' (' + $s.Status + ')')
    if ($s.Status -ne 'Running') {
        try { Start-Service $s.Name; Write-Status ('started service ' + $s.Name) } catch { Write-Status ('could not start ' + $s.Name + ': ' + $_.Exception.Message) }
    }
    if ($s.Name -eq 'MSSQLSERVER') { $candidates += 'localhost' } else { $candidates += ('.\' + $s.Name.Substring(6)) }
}
if ($svcs.Count -eq 0) { [void]$sb.AppendLine('SQL service    : none found') }
$candidates += '(localdb)\MSSQLLocalDB'
[System.IO.File]::WriteAllText($envFile, $sb.ToString(), $Utf8)

function New-Conn([string]$server, [string]$db) {
    $cs = "Server=$server;Database=$db;Integrated Security=SSPI;Pooling=false;Connect Timeout=15;TrustServerCertificate=True;Application Name=RetailBenchRunner"
    $c = New-Object System.Data.SqlClient.SqlConnection($cs)
    $c.add_InfoMessage([System.Data.SqlClient.SqlInfoMessageEventHandler]{
        param($sender, $e)
        foreach ($er in $e.Errors) {
            Write-Log ('-- ' + $er.Message)
            if ($er.Message -match ' done$|^Generated year|^Loaded year') { Write-Status ('   ' + $er.Message) }
        }
    })
    $c.Open()
    return $c
}

$Server = $null
foreach ($cand in ($candidates | Select-Object -Unique)) {
    try {
        $c = New-Conn $cand 'master'
        $cmd = $c.CreateCommand()
        $cmd.CommandText = "SELECT CAST(SERVERPROPERTY('Edition') AS nvarchar(128)) + ' | ' + CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(128))"
        $info = $cmd.ExecuteScalar()
        $c.Close()
        $Server = $cand
        Write-Status ("connected to $cand : $info")
        break
    } catch {
        Write-Status ("cannot connect to $cand : " + $_.Exception.Message.Split("`n")[0])
    }
}
if (-not $Server) {
    Write-Status 'NO SQL SERVER REACHABLE - stopping.'
    [System.IO.File]::WriteAllText($Done, "FAILED: no SQL Server instance reachable`r`n", $Utf8)
    exit 1
}

# ---------------- result-set output -------------------------------------------
function Format-Value($v) {
    if ($v -is [System.DBNull] -or $null -eq $v) { return 'NULL' }
    if ($v -is [datetime]) { return $v.ToString('yyyy-MM-dd HH:mm:ss', $Inv) }
    if ($v -is [byte[]])   { return '0x' + [System.BitConverter]::ToString($v).Replace('-', '') }
    return [System.Convert]::ToString($v, $Inv)
}
function Csv-Field([string]$s) {
    if ($s -match '[",\r\n]') { return '"' + $s.Replace('"', '""') + '"' }
    return $s
}
function Write-ResultSet($rdr, [string]$csvPath, [string]$planBase) {
    $n = $rdr.FieldCount
    $names = @(); for ($i = 0; $i -lt $n; $i++) { $names += $rdr.GetName($i) }
    if ($n -eq 1 -and $names[0] -like '*Showplan*') {
        while ($rdr.Read()) {
            $script:planNo++
            if ($planBase) {
                $p = "$planBase" + '_plan' + $script:planNo + '.sqlplan'
                [System.IO.File]::WriteAllText($p, [string]$rdr.GetValue(0), $Utf8)
                Write-Log ('   [actual execution plan saved: plans\' + (Split-Path $p -Leaf) + ']')
            }
        }
        return
    }
    $rows = New-Object System.Collections.Generic.List[object]
    while ($rdr.Read()) {
        $vals = New-Object string[] $n
        for ($i = 0; $i -lt $n; $i++) { $vals[$i] = Format-Value ($rdr.GetValue($i)) }
        $rows.Add($vals)
    }
    $w = New-Object int[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $w[$i] = [math]::Min(80, $names[$i].Length)
        foreach ($r in $rows) { $w[$i] = [math]::Max($w[$i], [math]::Min(80, $r[$i].Length)) }
    }
    $fmt = { param($arr) ($(for ($i = 0; $i -lt $n; $i++) { $s = $arr[$i]; if ($s.Length -gt 80) { $s = $s.Substring(0, 77) + '...' }; $s.PadRight($w[$i]) }) -join ' | ').TrimEnd() }
    Write-Log ''
    Write-Log (& $fmt $names)
    Write-Log (($(for ($i = 0; $i -lt $n; $i++) { '-' * $w[$i] }) -join '-+-'))
    foreach ($r in $rows) { Write-Log (& $fmt $r) }
    Write-Log ('(' + $rows.Count + ' rows)')
    if ($csvPath) {
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add((($names | ForEach-Object { Csv-Field $_ }) -join ','))
        foreach ($r in $rows) { $lines.Add((($r | ForEach-Object { Csv-Field $_ }) -join ',')) }
        [System.IO.File]::WriteAllLines($csvPath, $lines, $Utf8)
    }
}

function Invoke-Batch($conn, [string]$text, [string]$csvBase, [string]$planBase) {
    $cmd = $conn.CreateCommand()
    $cmd.CommandText = $text
    $cmd.CommandTimeout = 0
    $rdr = $null
    try {
        $rdr = $cmd.ExecuteReader()
        do {
            if ($rdr.FieldCount -gt 0) {
                $csv = $null
                if ($csvBase) { $script:rsNo++; $csv = $csvBase + '_' + $script:rsNo.ToString('00') + '.csv' }
                Write-ResultSet $rdr $csv $planBase
            }
        } while ($rdr.NextResult())
        $rdr.Close()
        return $true
    } catch {
        if ($rdr -and -not $rdr.IsClosed) { try { $rdr.Close() } catch { } }
        $msg = $_.Exception.Message
        if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
        Write-Log ('!! ERROR: ' + $msg)
        return $false
    }
}

function Invoke-SqlFile([string]$file, [string[]]$flags) {
    $path = Join-Path $SqlDir $file
    $base = [System.IO.Path]::GetFileNameWithoutExtension($file)
    $script:LogFile = Join-Path $ResDir ($base + '.txt')
    [System.IO.File]::WriteAllText($script:LogFile, "# Output of sql\$file  (server $Server, run " + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ")`r`n", $Utf8)
    $script:rsNo = 0; $script:planNo = 0
    $csvBase = $null; if ($flags -contains 'csv') { $csvBase = Join-Path $CsvDir $base }
    $text = [System.IO.File]::ReadAllText($path)
    $batches = [regex]::Split($text, '(?im)^[ \t]*GO[ \t]*\r?$')
    $conn = New-Conn $Server 'master'
    $errs = 0; $bi = 0
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($flags -contains 'plans') { [void](Invoke-Batch $conn 'SET STATISTICS XML ON;' $null $null) }
    foreach ($b in $batches) {
        if ($b.Trim() -eq '') { continue }
        $bi++
        $planBase = $null
        if ($flags -contains 'plans') {
            $m = [regex]::Match($b, 'Block (\d+)')
            if ($m.Success) { $planBase = Join-Path $PlanDir ($base.Substring(0, 2) + '_block' + $m.Groups[1].Value); $script:planNo = 0 }
        }
        $first = ($b.Trim() -split "`n" | Where-Object { $_.Trim() -ne '' -and $_.Trim() -notmatch '^(--|/\*|\*)' } | Select-Object -First 1)
        Write-Log ''
        Write-Log ("===== batch $bi : " + ([string]$first).Trim())
        $bsw = [System.Diagnostics.Stopwatch]::StartNew()
        $ok = Invoke-Batch $conn $b $csvBase $planBase
        Write-Log ("===== batch $bi finished in " + $bsw.ElapsedMilliseconds + ' ms' + $(if ($ok) { '' } else { ' WITH ERROR' }))
        if (-not $ok) { $errs++ }
    }
    try { $conn.Close() } catch { }
    Write-Status ("$file : $bi batches, $errs errors, " + [math]::Round($sw.Elapsed.TotalSeconds, 1) + ' s')
    return $errs
}

function Invoke-IsolationDemo {
    $script:LogFile = Join-Path $ResDir '07b_isolation_demo.txt'
    [System.IO.File]::WriteAllText($script:LogFile, "# Automated two-session isolation demo (script 07 part C), server $Server`r`n", $Utf8)
    $s1 = New-Conn $Server 'RetailSalesDW'
    $s2 = New-Conn $Server 'RetailSalesDW'
    $errs = 0
    Write-Log "`r`n### Session 1 (writer): price before"
    [void](Invoke-Batch $s1 'SELECT ProductKey, UnitPrice AS PriceBefore FROM dbo.DimProduct WHERE ProductKey = 1;' $null $null)
    Write-Log "`r`n### Session 1: BEGIN TRANSACTION + UPDATE price * 1.10, NOT committed"
    [void](Invoke-Batch $s1 'BEGIN TRANSACTION; UPDATE dbo.DimProduct SET UnitPrice = UnitPrice * 1.10 WHERE ProductKey = 1; SELECT ProductKey, UnitPrice AS PriceInsideOpenTransaction FROM dbo.DimProduct WHERE ProductKey = 1;' $null $null)
    Write-Log "`r`n### Session 2, C1: READ COMMITTED reader with LOCK_TIMEOUT 5000 ms (expected: blocked)"
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ok = Invoke-Batch $s2 'SET LOCK_TIMEOUT 5000; SELECT ProductKey, UnitPrice FROM dbo.DimProduct WHERE ProductKey = 1;' $null $null
    Write-Log ('   reader waited ' + $sw.ElapsedMilliseconds + ' ms; ' + $(if ($ok) { 'NOT blocked (unexpected)' } else { 'blocked by session 1 lock, as expected' }))
    Write-Log "`r`n### Session 2, C2: READ UNCOMMITTED (dirty read)"
    [void](Invoke-Batch $s2 'SET LOCK_TIMEOUT -1; SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED; SELECT ProductKey, UnitPrice AS DirtyReadPrice FROM dbo.DimProduct WHERE ProductKey = 1; SET TRANSACTION ISOLATION LEVEL READ COMMITTED;' $null $null)
    Write-Log "`r`n### Session 2, C3: SNAPSHOT (not blocked, last committed value)"
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if (-not (Invoke-Batch $s2 'SET TRANSACTION ISOLATION LEVEL SNAPSHOT; BEGIN TRANSACTION; SELECT ProductKey, UnitPrice AS SnapshotPrice FROM dbo.DimProduct WHERE ProductKey = 1; COMMIT TRANSACTION; SET TRANSACTION ISOLATION LEVEL READ COMMITTED;' $null $null)) { $errs++ }
    Write-Log ('   snapshot reader answered in ' + $sw.ElapsedMilliseconds + ' ms')
    Write-Log "`r`n### Session 1: ROLLBACK"
    if (-not (Invoke-Batch $s1 'ROLLBACK TRANSACTION; SELECT ProductKey, UnitPrice AS PriceAfterRollback FROM dbo.DimProduct WHERE ProductKey = 1;' $null $null)) { $errs++ }
    $s1.Close(); $s2.Close()
    Write-Status ("ISOLATION_DEMO : $errs errors")
    return $errs
}

# ---------------- run the steps -------------------------------------------------
$steps = Get-Content (Join-Path $PSScriptRoot 'run_config.txt') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') }
$total = 0; $aborted = $false
foreach ($line in $steps) {
    $parts = $line -split '\s+'
    $name = $parts[0]; $flags = @($parts | Select-Object -Skip 1)
    Write-Status ("start $name")
    try {
        if ($name -eq 'ISOLATION_DEMO') { $e = Invoke-IsolationDemo } else { $e = Invoke-SqlFile $name $flags }
    } catch {
        $e = 1
        Write-Status ("$name crashed: " + $_.Exception.Message)
    }
    $total += $e
    if ($e -gt 0 -and $flags -contains 'stop') { Write-Status "stopping: $name had errors and later steps depend on it"; $aborted = $true; break }
}
$summary = "server: $Server`r`nerrors: $total`r`naborted: $aborted`r`nfinished: " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "`r`n"
[System.IO.File]::WriteAllText($Done, $summary, $Utf8)
Write-Status ("=== finished, $total errors" + $(if ($aborted) { ', ABORTED' } else { '' }) + ' ===')

param(
    [string]$SqlServer = '(local)',
    [string]$SsasServer = 'localhost',
    [string]$SqlDatabase = 'Flight_DW',
    [string]$SsasDatabase = 'Flight_SSAS',
    [switch]$ForceReloadDW,
    [switch]$SyncPackagePaths,
    [switch]$DryRunLoader
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$repoRoot = $PSScriptRoot
$csvFlight = Join-Path $repoRoot 'flight_cleaned_50k.csv'
$csvStates = Join-Path $repoRoot 'Flight_SSAS\reference\airport_states.csv'
$sqlInit = Join-Path $repoRoot 'SQLQuery1.sql'
$sqlAccess = Join-Path $repoRoot 'sql\ssas_service_read_access.sql'
$sqlVerify = Join-Path $repoRoot 'sql\verify_load.sql'
$deployScript = Join-Path $repoRoot 'Flight_SSAS\scripts\Deploy-FlightSSAS.ps1'

Write-Host '====================================================================' -ForegroundColor Cyan
Write-Host '  FLIGHT DATA 2024 - 1-CLICK SETUP (SQL Flight_DW + SSAS FlightCube)' -ForegroundColor Cyan
Write-Host '====================================================================' -ForegroundColor Cyan
Write-Host "Thu muc repo : $repoRoot"
Write-Host "SQL Server   : $SqlServer  (DB: $SqlDatabase)"
Write-Host "SSAS Server  : $SsasServer (DB: $SsasDatabase)"
Write-Host ''

function Invoke-SqlBatches {
    param(
        [System.Data.SqlClient.SqlConnection]$Connection,
        [string]$SqlText
    )
    $batches = [regex]::Split($SqlText, '^\s*GO\s*(?:--.*)?$', [System.Text.RegularExpressions.RegexOptions]::Multiline -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    foreach ($batch in $batches) {
        $trimmed = $batch.Trim()
        if ($trimmed.Length -eq 0) { continue }
        $cmd = $Connection.CreateCommand()
        $cmd.CommandTimeout = 300
        $cmd.CommandText = $trimmed
        [void]$cmd.ExecuteNonQuery()
    }
}

function Test-FlightDwReady {
    param([string]$Server, [string]$Database, [string]$VerifySqlPath)
    $cs = "Data Source=$Server;Initial Catalog=$Database;Integrated Security=SSPI;TrustServerCertificate=True;Connect Timeout=10"
    $cn = New-Object System.Data.SqlClient.SqlConnection($cs)
    try {
        $cn.Open()
        $sql = (Get-Content -Raw -Encoding UTF8 $VerifySqlPath) -replace '(?im)^\s*USE\s+Flight_DW\s*;?\s*$', "USE [$Database];"
        Invoke-SqlBatches -Connection $cn -SqlText $sql
        return $true
    } catch {
        return $false
    } finally {
        if ($cn.State -ne 'Closed') { $cn.Close() }
        $cn.Dispose()
    }
}

function Parse-FlightCsvInMemory {
    param([string]$FlightCsvPath, [string]$StatesCsvPath)

    if (-not (Test-Path $FlightCsvPath)) { throw "Khong tim thay file CSV: $FlightCsvPath" }
    if (-not (Test-Path $StatesCsvPath)) { throw "Khong tim thay file airport_states.csv: $StatesCsvPath" }

    $stateMap = @{}
    foreach ($row in (Import-Csv -Path $StatesCsvPath -Encoding UTF8)) {
        $code = $row.AIRPORT_CODE.Trim()
        if ($code) {
            $stateMap[$code] = @{
                STATE_CODE = $row.STATE_CODE.Trim()
                STATE_NAME = $row.STATE_NAME.Trim()
            }
        }
    }

    $carriers = New-Object 'System.Collections.Generic.HashSet[string]'
    $airports = @{}
    $cancellations = New-Object 'System.Collections.Generic.HashSet[string]'
    $times = New-Object 'System.Collections.Generic.HashSet[int]'
    $dates = New-Object 'System.Collections.Generic.HashSet[string]'
    $rows = New-Object 'System.Collections.Generic.List[object]'

    $reader = [System.IO.File]::OpenText($FlightCsvPath)
    try {
        $header = $reader.ReadLine()
        if (-not $header) { throw 'File flight_cleaned_50k.csv rong.' }
        $parser = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser($FlightCsvPath, [System.Text.Encoding]::UTF8)
        $parser.TextFieldType = [Microsoft.VisualBasic.FileIO.FieldType]::Delimited
        $parser.SetDelimiters(',')
        $parser.HasFieldsEnclosedInQuotes = $true
        [void]$parser.ReadFields() # skip header
        try {
            while (-not $parser.EndOfData) {
                $f = $parser.ReadFields()
                if ($f.Length -lt 18) { continue }
                $flDate   = $f[0].Trim()
                $crsDep   = [int]$f[1].Trim()
                $crsArr   = [int]$f[2].Trim()
                $carrier  = $f[3].Trim()
                $orig     = $f[4].Trim()
                $origCity = $f[5].Trim()
                $dest     = $f[6].Trim()
                $destCity = $f[7].Trim()
                $dist     = [double]$f[8].Trim()
                $canc     = [int]$f[9].Trim()
                $cancCode = $f[10].Trim()
                if ([string]::IsNullOrWhiteSpace($cancCode)) { $cancCode = 'NA' }
                $depDel   = if ([string]::IsNullOrWhiteSpace($f[11])) { $null } else { [double]$f[11].Trim() }
                $arrDel   = if ([string]::IsNullOrWhiteSpace($f[12])) { $null } else { [double]$f[12].Trim() }
                $carDel   = if ([string]::IsNullOrWhiteSpace($f[13])) { $null } else { [double]$f[13].Trim() }
                $weaDel   = if ([string]::IsNullOrWhiteSpace($f[14])) { $null } else { [double]$f[14].Trim() }
                $nasDel   = if ([string]::IsNullOrWhiteSpace($f[15])) { $null } else { [double]$f[15].Trim() }
                $secDel   = if ([string]::IsNullOrWhiteSpace($f[16])) { $null } else { [double]$f[16].Trim() }
                $latDel   = if ([string]::IsNullOrWhiteSpace($f[17])) { $null } else { [double]$f[17].Trim() }

                [void]$carriers.Add($carrier)
                if (-not $airports.ContainsKey($orig)) { $airports[$orig] = $origCity }
                if (-not $airports.ContainsKey($dest)) { $airports[$dest] = $destCity }
                [void]$cancellations.Add($cancCode)
                [void]$times.Add($crsDep)
                [void]$dates.Add($flDate)

                $rows.Add([PSCustomObject]@{
                    FL_DATE=$flDate; CRS_DEP=$crsDep; CRS_ARR=$crsArr; CARRIER=$carrier
                    ORIG=$orig; DEST=$dest; DIST=$dist; CANC=$canc; CANC_CODE=$cancCode
                    DEP_DEL=$depDel; ARR_DEL=$arrDel; CAR_DEL=$carDel; WEA_DEL=$weaDel
                    NAS_DEL=$nasDel; SEC_DEL=$secDel; LAT_DEL=$latDel
                })
            }
        } finally {
            $parser.Close()
        }
    } finally {
        $reader.Close()
    }

    return @{
        StateMap = $stateMap
        Carriers = $carriers
        Airports = $airports
        Cancellations = $cancellations
        Times = $times
        Dates = $dates
        Rows = $rows
    }
}

Add-Type -AssemblyName Microsoft.VisualBasic

if ($DryRunLoader) {
    Write-Host '[DryRun] Dang kiem tra bo doc CSV va tinh 11 chi tieu trong bo nho...' -ForegroundColor Yellow
    $parsed = Parse-FlightCsvInMemory -FlightCsvPath $csvFlight -StatesCsvPath $csvStates
    $nullState = 0
    foreach ($code in $parsed.Airports.Keys) {
        if (-not $parsed.StateMap.ContainsKey($code)) { $nullState++ }
    }
    $bandCounts = @{ 'Sáng'=0; 'Trưa'=0; 'Chiều'=0; 'Tối'=0 }
    foreach ($t in $parsed.Times) {
        $h = ([math]::Floor($t / 100)) % 24
        if ($h -ge 6 -and $h -le 11) { $bandCounts['Sáng']++ }
        elseif ($h -ge 12 -and $h -le 13) { $bandCounts['Trưa']++ }
        elseif ($h -ge 14 -and $h -le 17) { $bandCounts['Chiều']++ }
        else { $bandCounts['Tối']++ }
    }
    $cancSum = ($parsed.Rows | Where-Object { $_.CANC -eq 1 }).Count
    $nullDep = ($parsed.Rows | Where-Object { $null -eq $_.DEP_DEL }).Count
    $nullArr = ($parsed.Rows | Where-Object { $null -eq $_.ARR_DEL }).Count

    Write-Host ("  DIM_CARRIER      : {0} (expected 15)" -f $parsed.Carriers.Count)
    Write-Host ("  DIM_AIRPORT      : {0} (expected 342, nullState={1})" -f $parsed.Airports.Count, $nullState)
    Write-Host ("  DIM_CANCELLATION : {0} (expected 4)" -f $parsed.Cancellations.Count)
    Write-Host ("  DIM_TIME         : {0} (expected 1201 | Sang={1} Trua={2} Chieu={3} Toi={4})" -f $parsed.Times.Count, $bandCounts['Sáng'], $bandCounts['Trưa'], $bandCounts['Chiều'], $bandCounts['Tối'])
    Write-Host ("  DIM_DATE         : {0} (expected 366)" -f $parsed.Dates.Count)
    Write-Host ("  FACT_FLIGHT      : {0} (expected 50142 | Cancelled={1} NullDep={2} NullArr={3})" -f $parsed.Rows.Count, $cancSum, $nullDep, $nullArr)

    if ($parsed.Carriers.Count -ne 15 -or $parsed.Airports.Count -ne 342 -or $nullState -ne 0 -or
        $parsed.Cancellations.Count -ne 4 -or $parsed.Times.Count -ne 1201 -or $parsed.Dates.Count -ne 366 -or
        $parsed.Rows.Count -ne 50142 -or $cancSum -ne 868 -or $nullDep -ne 835 -or $nullArr -ne 1255) {
        throw 'DryRunLoader phat hien sai lech so lieu!'
    }
    Write-Host '[PASS] DryRunLoader khop 100% toan bo chi tieu!' -ForegroundColor Green
    exit 0
}

# ====================================================================
# BUOC 1: KIEM TRA SQL SERVER VA KHOI TAO / NAP FLIGHT_DW
# ====================================================================
Write-Host '[1/5] Kiem tra SQL Server va kho du lieu Flight_DW...' -ForegroundColor Yellow

$masterCs = "Data Source=$SqlServer;Initial Catalog=master;Integrated Security=SSPI;TrustServerCertificate=True;Connect Timeout=15"
$masterCn = New-Object System.Data.SqlClient.SqlConnection($masterCs)
try {
    $masterCn.Open()
    Write-Host "  [OK] Ket noi SQL Server ($SqlServer) thanh cong." -ForegroundColor Green
} catch {
    throw "Khong ket noi duoc SQL Server '$SqlServer'. Hay kiem tra dich vu SQL Server dang chay, hoac truyen -SqlServer 'TEN_SERVER'. Loi: $($_.Exception.Message)"
} finally {
    if ($masterCn.State -ne 'Closed') { $masterCn.Close() }
    $masterCn.Dispose()
}

$dwReady = (-not $ForceReloadDW) -and (Test-FlightDwReady -Server $SqlServer -Database $SqlDatabase -VerifySqlPath $sqlVerify)
if ($dwReady) {
    Write-Host "  [OK] Database '$SqlDatabase' da co du lieu chuan (11/11 PASS), giu nguyen khong nap lai." -ForegroundColor Green
} else {
    Write-Host "  -> Khoi tao schema '$SqlDatabase' tu SQLQuery1.sql va nap 50.142 dong tu CSV..." -ForegroundColor Cyan
    $initSql = (Get-Content -Raw -Encoding UTF8 $sqlInit) `
        -replace "(?i)name\s*=\s*'Flight_DW'", "name = '$SqlDatabase'" `
        -replace '(?im)\bCREATE\s+DATABASE\s+Flight_DW\b', "CREATE DATABASE [$SqlDatabase]" `
        -replace '(?im)^\s*USE\s+Flight_DW\s*;?\s*$', "USE [$SqlDatabase];"

    $cnInit = New-Object System.Data.SqlClient.SqlConnection($masterCs)
    $cnInit.Open()
    try { Invoke-SqlBatches -Connection $cnInit -SqlText $initSql } finally { $cnInit.Close(); $cnInit.Dispose() }

    $parsed = Parse-FlightCsvInMemory -FlightCsvPath $csvFlight -StatesCsvPath $csvStates

    $dwCs = "Data Source=$SqlServer;Initial Catalog=$SqlDatabase;Integrated Security=SSPI;TrustServerCertificate=True;Connect Timeout=30"
    $cn = New-Object System.Data.SqlClient.SqlConnection($dwCs)
    $cn.Open()
    try {
        # 1. DIM_CARRIER
        $carrierMap = @{}
        foreach ($c in ($parsed.Carriers | Sort-Object)) {
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO dbo.DIM_CARRIER (CARRIER_CODE) OUTPUT INSERTED.CARRIER_ID VALUES (@c)'
            [void]$cmd.Parameters.AddWithValue('@c', $c)
            $carrierMap[$c] = [int]$cmd.ExecuteScalar()
        }

        # 2. DIM_AIRPORT
        $airportMap = @{}
        foreach ($code in ($parsed.Airports.Keys | Sort-Object)) {
            $city = $parsed.Airports[$code]
            $stCode = if ($parsed.StateMap.ContainsKey($code)) { $parsed.StateMap[$code].STATE_CODE } else { [DBNull]::Value }
            $stName = if ($parsed.StateMap.ContainsKey($code)) { $parsed.StateMap[$code].STATE_NAME } else { [DBNull]::Value }
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO dbo.DIM_AIRPORT (AIRPORT_CODE, CITY_NAME, STATE_CODE, STATE_NAME) OUTPUT INSERTED.AIRPORT_ID VALUES (@a, @city, @sc, @sn)'
            [void]$cmd.Parameters.AddWithValue('@a', $code)
            [void]$cmd.Parameters.AddWithValue('@city', $city)
            [void]$cmd.Parameters.AddWithValue('@sc', $stCode)
            [void]$cmd.Parameters.AddWithValue('@sn', $stName)
            $airportMap[$code] = [int]$cmd.ExecuteScalar()
        }

        # 3. DIM_CANCELLATION
        $reasonLookup = @{
            'A'  = 'Carrier'
            'B'  = 'Weather'
            'C'  = 'National Air System'
            'D'  = 'Security'
            'NA' = 'None'
        }
        $cancelMap = @{}
        foreach ($cc in ($parsed.Cancellations | Sort-Object)) {
            $reason = if ($reasonLookup.ContainsKey($cc)) { $reasonLookup[$cc] } else { 'Other' }
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO dbo.DIM_CANCELLATION (CANCELLATION_CODE, CANCELLATION_REASON) OUTPUT INSERTED.CANCELLATION_ID VALUES (@c, @r)'
            [void]$cmd.Parameters.AddWithValue('@c', $cc)
            [void]$cmd.Parameters.AddWithValue('@r', $reason)
            $cancelMap[$cc] = [int]$cmd.ExecuteScalar()
        }

        # 4. DIM_TIME
        $timeMap = @{}
        foreach ($t in ($parsed.Times | Sort-Object)) {
            $h = ([math]::Floor($t / 100)) % 24
            $band = if ($h -ge 6 -and $h -le 11) { 'Sáng' }
                    elseif ($h -ge 12 -and $h -le 13) { 'Trưa' }
                    elseif ($h -ge 14 -and $h -le 17) { 'Chiều' }
                    else { 'Tối' }
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO dbo.DIM_TIME (CRS_TIME, HOUR_NUM, TIME_OF_DAY) OUTPUT INSERTED.TIME_ID VALUES (@t, @h, @b)'
            [void]$cmd.Parameters.AddWithValue('@t', [int]$t)
            [void]$cmd.Parameters.AddWithValue('@h', [int]$h)
            [void]$cmd.Parameters.AddWithValue('@b', $band)
            $timeMap[$t] = [int]$cmd.ExecuteScalar()
        }

        # 5. DIM_DATE
        $dateMap = @{}
        foreach ($ds in ($parsed.Dates | Sort-Object)) {
            $dt = [datetime]::ParseExact($ds, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
            $q = [int][math]::Ceiling($dt.Month / 3.0)
            $cmd = $cn.CreateCommand()
            $cmd.CommandText = 'INSERT INTO dbo.DIM_DATE (FL_DATE, YEAR_NUM, QUARTER_NUM, MONTH_NUM, DAY_NUM) OUTPUT INSERTED.DATE_ID VALUES (@d, @y, @q, @m, @day)'
            [void]$cmd.Parameters.AddWithValue('@d', $dt)
            [void]$cmd.Parameters.AddWithValue('@y', $dt.Year)
            [void]$cmd.Parameters.AddWithValue('@q', $q)
            [void]$cmd.Parameters.AddWithValue('@m', $dt.Month)
            [void]$cmd.Parameters.AddWithValue('@day', $dt.Day)
            $dateMap[$ds] = [int]$cmd.ExecuteScalar()
        }

        # 6. FACT_FLIGHT via SqlBulkCopy
        $table = New-Object System.Data.DataTable
        foreach ($colSpec in @(
            @('DATE_ID', [int]), @('DEP_TIME_ID', [int]), @('CARRIER_ID', [int]),
            @('ORIGIN_AIRPORT_ID', [int]), @('DEST_AIRPORT_ID', [int]), @('CANCELLATION_ID', [int]),
            @('CRS_DEP_TIME', [int]), @('CRS_ARR_TIME', [int]),
            @('DISTANCE', [double]), @('CANCELLED', [int]),
            @('DEP_DELAY', [double]), @('ARR_DELAY', [double]),
            @('CARRIER_DELAY', [double]), @('WEATHER_DELAY', [double]),
            @('NAS_DELAY', [double]), @('SECURITY_DELAY', [double]), @('LATE_AIRCRAFT_DELAY', [double])
        )) {
            $col = New-Object System.Data.DataColumn($colSpec[0], $colSpec[1])
            $col.AllowDBNull = $true
            [void]$table.Columns.Add($col)
        }

        foreach ($r in $parsed.Rows) {
            $dr = $table.NewRow()
            $dr['DATE_ID']             = $dateMap[$r.FL_DATE]
            $dr['DEP_TIME_ID']         = $timeMap[$r.CRS_DEP]
            $dr['CARRIER_ID']          = $carrierMap[$r.CARRIER]
            $dr['ORIGIN_AIRPORT_ID']   = $airportMap[$r.ORIG]
            $dr['DEST_AIRPORT_ID']     = $airportMap[$r.DEST]
            $dr['CANCELLATION_ID']     = $cancelMap[$r.CANC_CODE]
            $dr['CRS_DEP_TIME']        = $r.CRS_DEP
            $dr['CRS_ARR_TIME']        = $r.CRS_ARR
            $dr['DISTANCE']            = $r.DIST
            $dr['CANCELLED']           = $r.CANC
            $dr['DEP_DELAY']           = if ($null -eq $r.DEP_DEL) { [DBNull]::Value } else { $r.DEP_DEL }
            $dr['ARR_DELAY']           = if ($null -eq $r.ARR_DEL) { [DBNull]::Value } else { $r.ARR_DEL }
            $dr['CARRIER_DELAY']       = if ($null -eq $r.CAR_DEL) { [DBNull]::Value } else { $r.CAR_DEL }
            $dr['WEATHER_DELAY']       = if ($null -eq $r.WEA_DEL) { [DBNull]::Value } else { $r.WEA_DEL }
            $dr['NAS_DELAY']           = if ($null -eq $r.NAS_DEL) { [DBNull]::Value } else { $r.NAS_DEL }
            $dr['SECURITY_DELAY']      = if ($null -eq $r.SEC_DEL) { [DBNull]::Value } else { $r.SEC_DEL }
            $dr['LATE_AIRCRAFT_DELAY'] = if ($null -eq $r.LAT_DEL) { [DBNull]::Value } else { $r.LAT_DEL }
            $table.Rows.Add($dr)
        }

        $bulk = New-Object System.Data.SqlClient.SqlBulkCopy($cn, [System.Data.SqlClient.SqlBulkCopyOptions]::CheckConstraints, $null)
        $bulk.DestinationTableName = 'dbo.FACT_FLIGHT'
        $bulk.BulkCopyTimeout = 300
        $bulk.BatchSize = 5000
        foreach ($col in $table.Columns) {
            [void]$bulk.ColumnMappings.Add($col.ColumnName, $col.ColumnName)
        }
        $bulk.WriteToServer($table)
        $bulk.Close()
    } finally {
        $cn.Close(); $cn.Dispose()
    }

    if (-not (Test-FlightDwReady -Server $SqlServer -Database $SqlDatabase -VerifySqlPath $sqlVerify)) {
        throw "Kiem dinh 11 chi tieu trong sql/verify_load.sql that bai!"
    }
    Write-Host "  [OK] Da nap xong 50.142 dong vao '$SqlDatabase' va dat 11/11 kiem dinh!" -ForegroundColor Green
}

# ====================================================================
# BUOC 2: CAP QUYEN DOC CHO DICH VU SSAS
# ====================================================================
Write-Host '[2/5] Cap quyen doc Flight_DW cho dich vu SSAS...' -ForegroundColor Yellow
$accessSql = (Get-Content -Raw -Encoding UTF8 $sqlAccess) -replace '(?im)^\s*USE\s+Flight_DW\s*;?\s*$', "USE [$SqlDatabase];"
$cnAcc = New-Object System.Data.SqlClient.SqlConnection($masterCs)
try {
    $cnAcc.Open()
    Invoke-SqlBatches -Connection $cnAcc -SqlText $accessSql
    Write-Host '  [OK] Da cap quyen SELECT cho NT SERVICE\MSSQLServerOLAPService.' -ForegroundColor Green
} catch {
    Write-Host "  [CANH BAO] Khong tu cap quyen duoc (co the dich vu SSAS dung tai khoan khac hoac can quyen sysadmin): $($_.Exception.Message)" -ForegroundColor DarkYellow
} finally {
    if ($cnAcc.State -ne 'Closed') { $cnAcc.Close() }
    $cnAcc.Dispose()
}

# ====================================================================
# BUOC 3: DEPLOY & PROCESS KHOI DA CHIEU SSAS (FLIGHTCUBE)
# ====================================================================
Write-Host '[3/5] Build, Deploy & Process khoi FlightCube len SSAS...' -ForegroundColor Yellow
$olapSvc = Get-Service -Name 'MSSQLServerOLAPService' -ErrorAction SilentlyContinue
if ($olapSvc -and $olapSvc.Status -ne 'Running') {
    throw "Dich vu SSAS (MSSQLServerOLAPService) dang tat ($($olapSvc.Status)). Hay bat dich vu SSAS trong Services.msc truoc khi chay lai."
}
& $deployScript -SsasServer $SsasServer -DatabaseName $SsasDatabase -SqlServer $SqlServer -SqlDatabase $SqlDatabase
Write-Host "  [OK] Da Deploy & Process thanh cong $SsasServer / $SsasDatabase (FlightCube)." -ForegroundColor Green

# ====================================================================
# BUOC 4: TAO FILE CAU HINH VISUAL STUDIO (.dwproj.user) CHO TAB BROWSER
# ====================================================================
Write-Host '[4/5] Cau hinh Visual Studio TargetServer / TargetDatabase cho tab Browser...' -ForegroundColor Yellow
$userCfgPath = Join-Path $repoRoot 'Flight_SSAS\Flight_SSAS.dwproj.user'
$userXml = @"
<AnalysisServicesUserConfiguration xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:ddl2="http://schemas.microsoft.com/analysisservices/2003/engine/2" xmlns:ddl2_2="http://schemas.microsoft.com/analysisservices/2003/engine/2/2" xmlns:ddl100_100="http://schemas.microsoft.com/analysisservices/2008/engine/100/100" xmlns:ddl200="http://schemas.microsoft.com/analysisservices/2010/engine/200" xmlns:ddl200_200="http://schemas.microsoft.com/analysisservices/2010/engine/200/200" xmlns:ddl300="http://schemas.microsoft.com/analysisservices/2011/engine/300" xmlns:ddl300_300="http://schemas.microsoft.com/analysisservices/2011/engine/300/300" xmlns:ddl400="http://schemas.microsoft.com/analysisservices/2012/engine/400" xmlns:ddl400_400="http://schemas.microsoft.com/analysisservices/2012/engine/400/400" xmlns:ddl500="http://schemas.microsoft.com/analysisservices/2013/engine/500" xmlns:ddl500_500="http://schemas.microsoft.com/analysisservices/2013/engine/500/500" xmlns:dwd="http://schemas.microsoft.com/DataWarehouse/Designer/1.0">
  <Configurations>
    <Configuration>
      <Name>Development</Name>
      <Options>
        <TargetServer>$SsasServer</TargetServer>
        <TargetDatabase>$SsasDatabase</TargetDatabase>
        <StartObject>
          <ObjectId></ObjectId>
          <ObjectType>Current</ObjectType>
        </StartObject>
      </Options>
    </Configuration>
  </Configurations>
</AnalysisServicesUserConfiguration>
"@
[System.IO.File]::WriteAllText($userCfgPath, $userXml, [System.Text.Encoding]::UTF8)
Write-Host "  [OK] Da ghi Flight_SSAS.dwproj.user -> Server=$SsasServer, Database=$SsasDatabase." -ForegroundColor Green

if ($SyncPackagePaths) {
    $dtsxPath = Join-Path $repoRoot 'SSIS\Package.dtsx'
    $dtsx = Get-Content -Raw -Encoding UTF8 $dtsxPath
    $dtsx = $dtsx.Replace('D:\OLAPSSIS\SSIS\flight_cleaned_50k.csv', $csvFlight)
    $dtsx = $dtsx.Replace('D:\OLAPSSIS\SSIS\Flight_SSAS\reference\airport_states.csv', $csvStates)
    [System.IO.File]::WriteAllText($dtsxPath, $dtsx, [System.Text.Encoding]::UTF8)
    Write-Host "  [OK] Da cap nhat duong dan CSV trong SSIS/Package.dtsx ve thu muc hien tai." -ForegroundColor Green
}

# ====================================================================
# BUOC 5: KIEM CHUNG TRUY VAN MDX SONG TREN FLIGHTCUBE
# ====================================================================
Write-Host '[5/5] Kiem chung truy van MDX truc tiep tren FlightCube...' -ForegroundColor Yellow
. (Join-Path $repoRoot 'Flight_SSAS\scripts\Initialize-SSASClient.ps1')
Initialize-FlightSSASClient
$adomd = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection("Data Source=$SsasServer;Initial Catalog=$SsasDatabase")
$adomd.Open()
try {
    $cmd = $adomd.CreateCommand()
    $cmd.CommandText = 'SELECT {[Measures].[Total Flights], [Measures].[Operated Flights], [Measures].[Cancelled Flights]} ON COLUMNS FROM [FlightCube]'
    $rd = $cmd.ExecuteReader()
    if ($rd.Read()) {
        $tot = [int64]$rd[0]; $op = [int64]$rd[1]; $can = [int64]$rd[2]
        Write-Host ("  [OK] FlightCube LIVE: Total={0} | Operated={1} | Cancelled={2}" -f $tot, $op, $can) -ForegroundColor Green
        if ($tot -ne 50142 -or $op -ne 49274 -or $can -ne 868) {
            throw "So lieu FlightCube khong khop (ky vong 50142 / 49274 / 868)!"
        }
    }
    $rd.Close()
} finally {
    $adomd.Close(); $adomd.Dispose()
}

Write-Host ''
Write-Host '====================================================================' -ForegroundColor Green
Write-Host '  [PASS] HOAN TAT! SAN SANG DEMO TREN MAY NAY!' -ForegroundColor Green
Write-Host '  1. Mo SSIS.slnx -> Flight_SSAS -> Cubes -> FlightCube.cube -> Browser' -ForegroundColor Green
Write-Host '  2. Mo Excel: Flight_SSAS\Excel_PivotTable_15_cau.xlsx' -ForegroundColor Green
Write-Host '  3. Mo Demo Q1-Q2: Flight_SSAS\Demo_Top3_Huy_Q1_Q2_Pivot.xlsx' -ForegroundColor Green
Write-Host '====================================================================' -ForegroundColor Green

param(
    [string]$ProjectRoot = ".",
    [string]$FeatureDir = "supabase\feature_sql",
    [string]$SqlPath = "",
    [string]$LogDir = "logs\sql-master",
    [string]$DbUrl = "",
    [switch]$VerifyOnly,
    [switch]$SkipVerify,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$VerifySql = @"
select table_name, grantee, string_agg(privilege_type, ', ' order by privilege_type) as privileges
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name in ('attendance_breaks', 'attendance_photos', 'attendance_site_visits')
  and grantee in ('authenticated', 'service_role', 'anon')
group by table_name, grantee
order by table_name, grantee;
"@

function Write-Log {
    param([string]$Msg, [string]$LogFile, [string]$Color = "Cyan")
    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Msg
    Write-Host $line -ForegroundColor $Color
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
}

function Run-PsqlFile {
    param([string]$File, [string]$Conn, [string]$Label, [string]$LogFile)
    $psql = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $psql) {
        throw "psql PATH mein nahi hai. PostgreSQL client install karein ya Supabase SQL Editor use karein."
    }

    if ($DryRun) {
        Write-Log "DRY-RUN OK: $Label ($File)" $LogFile "Yellow"
        return
    }

    if (-not $Force) {
        $ans = Read-Host "Run $Label? (y/N)"
        if ($ans -notin @("y", "Y", "yes", "YES")) {
            Write-Log "SKIPPED: $Label" $LogFile "Yellow"
            return
        }
    }

    & $psql.Source $Conn -v ON_ERROR_STOP=1 -f $File 2>&1 | Tee-Object -FilePath $LogFile -Append
    if ($LASTEXITCODE -ne 0) {
        throw "psql failed on $Label (exit $LASTEXITCODE)"
    }
    Write-Log "SUCCESS: $Label" $LogFile "Green"
}

$root = (Resolve-Path -LiteralPath $ProjectRoot).Path
$logsPath = Join-Path $root $LogDir
New-Item -ItemType Directory -Path $logsPath -Force | Out-Null
$logFile = Join-Path $logsPath ("sql-master-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))

if ([string]::IsNullOrWhiteSpace($DbUrl)) { $DbUrl = $env:DATABASE_URL }
if ([string]::IsNullOrWhiteSpace($DbUrl)) { $DbUrl = $env:SUPABASE_DB_URL }

if (-not $DryRun -and [string]::IsNullOrWhiteSpace($DbUrl)) {
    throw "DbUrl / DATABASE_URL / SUPABASE_DB_URL set nahi hai."
}

if ($VerifyOnly) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "ap_verify.sql"
    Set-Content -LiteralPath $tmp -Value $VerifySql -Encoding UTF8
    try {
        Run-PsqlFile -File $tmp -Conn $DbUrl -Label "VerifyOnly" -LogFile $logFile
    }
    finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    exit 0
}

if (-not [string]::IsNullOrWhiteSpace($SqlPath)) {
    $target = if ([System.IO.Path]::IsPathRooted($SqlPath)) { $SqlPath } else { Join-Path $root $SqlPath }
    Run-PsqlFile -File $target -Conn $DbUrl -Label (Split-Path -Leaf $target) -LogFile $logFile
}
else {
    $dir = Join-Path $root $FeatureDir
    if (-not (Test-Path -LiteralPath $dir)) {
        $dir = Join-Path $root "supabase\migrations"
        Write-Log "FeatureDir nahi mila, fallback: $dir" $logFile "Yellow"
    }
    if (-not (Test-Path -LiteralPath $dir)) {
        throw "SQL folder nahi mila: $dir"
    }
    $files = @(Get-ChildItem -LiteralPath $dir -Filter "*.sql" | Sort-Object Name)
    if ($files.Count -eq 0) {
        throw "Koi .sql file nahi mili: $dir"
    }
    foreach ($f in $files) {
        Run-PsqlFile -File $f.FullName -Conn $DbUrl -Label $f.Name -LogFile $logFile
    }
}

if (-not $SkipVerify -and -not $DryRun) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "ap_verify_post.sql"
    Set-Content -LiteralPath $tmp -Value $VerifySql -Encoding UTF8
    try {
        Run-PsqlFile -File $tmp -Conn $DbUrl -Label "PostVerify" -LogFile $logFile
    }
    finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

Write-Log "Log saved: $logFile" $logFile "Green"

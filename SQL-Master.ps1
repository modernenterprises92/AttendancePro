param(
    [string]$ProjectRoot = ".",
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
  and table_name in ('company_members', 'company_settings', 'attendance_breaks', 'attendance_site_visits')
  and grantee in ('authenticated', 'service_role', 'anon')
group by table_name, grantee
order by table_name, grantee;

select tablename, policyname, roles, cmd
from pg_policies
where schemaname = 'public'
  and tablename in ('company_members', 'company_settings', 'attendance_breaks', 'attendance_site_visits')
order by tablename, policyname;

select routine_name, grantee, privilege_type
from information_schema.routine_privileges
where specific_schema = 'public'
  and routine_name in ('is_super_admin', 'has_company_access', 'has_company_role', 'record_attendance_event', 'record_attendance_site_visit')
  and grantee in ('authenticated', 'service_role', 'anon')
order by routine_name, grantee, privilege_type;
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

if ($VerifyOnly) {
    if (-not $DryRun -and [string]::IsNullOrWhiteSpace($DbUrl)) {
        throw "VerifyOnly ke liye DbUrl / DATABASE_URL / SUPABASE_DB_URL set karein."
    }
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
    if (-not $DryRun -and [string]::IsNullOrWhiteSpace($DbUrl)) {
        throw "Standalone SqlPath ke liye DbUrl / DATABASE_URL / SUPABASE_DB_URL set karein."
    }
    $target = if ([System.IO.Path]::IsPathRooted($SqlPath)) { $SqlPath } else { Join-Path $root $SqlPath }
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        throw "SQL file nahi mili: $target"
    }
    Run-PsqlFile -File $target -Conn $DbUrl -Label (Split-Path -Leaf $target) -LogFile $logFile
}
else {
    $npx = Get-Command npx -ErrorAction SilentlyContinue
    if (-not $npx) {
        throw "npx nahi mila. Node.js/npm install karke project root se dobara try karein."
    }

    $pushArgs = @("supabase", "db", "push")
    if ($Force) { $pushArgs += "--yes" }
    if ($DryRun) {
        Write-Log "DRY-RUN: npx $($pushArgs -join ' ') — Supabase migration history ke mutabik sirf pending versions apply hongi." $logFile "Yellow"
    }
    else {
        if (-not $Force) {
            $ans = Read-Host "Linked Supabase project par pending migrations apply karein? (y/N)"
            if ($ans -notin @("y", "Y", "yes", "YES")) {
                Write-Log "SKIPPED: Supabase db push" $logFile "Yellow"
                exit 0
            }
        }

        Push-Location $root
        try {
            & $npx.Source @pushArgs 2>&1 | Tee-Object -FilePath $logFile -Append
            if ($LASTEXITCODE -ne 0) {
                throw "supabase db push failed (exit $LASTEXITCODE)"
            }
        }
        finally {
            Pop-Location
        }
        Write-Log "SUCCESS: Supabase applied pending migrations using migration history." $logFile "Green"
    }
}

if (-not $SkipVerify -and -not $DryRun -and -not [string]::IsNullOrWhiteSpace($DbUrl)) {
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "ap_verify_post.sql"
    Set-Content -LiteralPath $tmp -Value $VerifySql -Encoding UTF8
    try {
        Run-PsqlFile -File $tmp -Conn $DbUrl -Label "PostVerify" -LogFile $logFile
    }
    finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}
elseif (-not $SkipVerify -and -not $DryRun -and [string]::IsNullOrWhiteSpace($DbUrl)) {
    Write-Log "Post-deploy SQL verification skipped: set DbUrl / DATABASE_URL / SUPABASE_DB_URL to run grants and RLS checks." $logFile "Yellow"
}

Write-Log "Log saved: $logFile" $logFile "Green"

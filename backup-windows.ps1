param(
    [string]$ProjectDir = $PSScriptRoot,
    [string]$ProjectName = $(if ($env:COMPOSE_PROJECT_NAME) { $env:COMPOSE_PROJECT_NAME } else { 'job-hunter' })
)
$ErrorActionPreference = 'Stop'
$backup = Join-Path $PSScriptRoot 'migration'
function Dc {
    & docker compose -p $ProjectName @args
    if ($LASTEXITCODE -ne 0) { throw "Docker Compose failed: $LASTEXITCODE" }
}
if (Test-Path $backup) { throw "Backup directory already exists: $backup" }
Push-Location $ProjectDir
try {
    if (!(Test-Path '.env')) { throw 'Missing original .env' }
    New-Item -ItemType Directory -Path $backup | Out-Null
    Copy-Item '.env' (Join-Path $backup '.env')
    foreach ($directory in @('cv', 'models')) {
        if (Test-Path $directory) { Copy-Item $directory (Join-Path $backup $directory) -Recurse }
    }
    Dc up -d postgres
    Dc stop n8n
    Dc run --rm --no-deps --user '0:0' -v "${backup}:/backup" --entrypoint tar n8n -czf /backup/n8n.tar.gz -C /home/node/.n8n .
    $dump = '/tmp/jobhunter-migration.dump'
    Dc exec -T postgres pg_dump -U jobhunter -d jobhunter -Fc -f $dump
    Dc cp "postgres:$dump" (Join-Path $backup 'jobhunter.dump')
    Dc exec -T postgres rm -f $dump
    foreach ($file in @('n8n.tar.gz','jobhunter.dump')) {
        if ((Get-Item (Join-Path $backup $file)).Length -le 0) { throw "Empty backup: $file" }
    }
    Set-Content -Path (Join-Path $backup 'COMPLETE') -Value 'ok' -Encoding ascii
    Write-Host "Backup complete: $backup"
    Write-Host 'Original n8n remains stopped. Do not run both instances at the same time.'
} finally { Pop-Location }

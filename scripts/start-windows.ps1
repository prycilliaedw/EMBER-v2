$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $projectRoot

$databasePath = Join-Path $projectRoot 'database/database.sqlite'
if (-not (Test-Path -LiteralPath $databasePath -PathType Leaf)) {
    throw 'database/database.sqlite is missing. Use the portable package ZIP, not the GitHub source ZIP.'
}
if ((Get-Item -LiteralPath $databasePath).Length -lt 10000000) {
    throw 'The SQLite snapshot is too small to contain the EMBER dataset. Re-extract the latest portable ZIP.'
}

$envPath = Join-Path $projectRoot '.env'
if (-not (Test-Path -LiteralPath $envPath)) {
    Copy-Item -LiteralPath (Join-Path $projectRoot '.env.example') -Destination $envPath
}

$databasePathForEnv = $databasePath.Replace('\', '/')
$lines = @(Get-Content -LiteralPath $envPath)
$outputLines = [System.Collections.Generic.List[string]]::new()
$hasConnection = $false
$hasDatabase = $false
foreach ($line in $lines) {
    if ($line -match '^DB_URL=') {
        continue
    }
    if ($line -match '^DB_CONNECTION=') {
        $outputLines.Add('DB_CONNECTION=sqlite')
        $hasConnection = $true
        continue
    }
    if ($line -match '^DB_DATABASE=') {
        $outputLines.Add("DB_DATABASE=$databasePathForEnv")
        $hasDatabase = $true
        continue
    }
    $outputLines.Add($line)
}
if (-not $hasConnection) {
    $outputLines.Add('DB_CONNECTION=sqlite')
}
if (-not $hasDatabase) {
    $outputLines.Add("DB_DATABASE=$databasePathForEnv")
}
[System.IO.File]::WriteAllText(
    $envPath,
    ($outputLines -join [Environment]::NewLine) + [Environment]::NewLine,
    [System.Text.UTF8Encoding]::new($false)
)

$env:DB_CONNECTION = 'sqlite'
$env:DB_DATABASE = $databasePathForEnv
$env:MAPBIOMAS_PYTHON_EXECUTABLE = 'python'

if (-not (Get-Command php -ErrorAction SilentlyContinue)) {
    throw 'PHP CLI is missing. Install PHP 8.3+ and add php.exe to PATH.'
}
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'vendor/autoload.php'))) {
    throw 'Composer dependencies are missing. Run composer install first.'
}

$appKeyLine = Get-Content -LiteralPath $envPath | Where-Object { $_ -match '^APP_KEY=' } | Select-Object -First 1
if (-not $appKeyLine -or $appKeyLine -match '^APP_KEY=\s*$') {
    & php artisan key:generate --force
    if ($LASTEXITCODE -ne 0) { throw 'Could not generate the Laravel application key.' }
}

& php artisan config:clear
if ($LASTEXITCODE -ne 0) { throw 'Could not clear Laravel config cache.' }
& php artisan migrate --seed
if ($LASTEXITCODE -ne 0) { throw 'Database migration/seeding failed.' }
& php artisan ember:verify-portable-data --minimum=35606
if ($LASTEXITCODE -ne 0) { throw 'The connected dashboard data is incomplete.' }

if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'public/build/manifest.json'))) {
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        throw 'Node.js/npm is missing. Install frontend dependencies and build assets with npm install and npm run build.'
    }
    & npm run build
    if ($LASTEXITCODE -ne 0) { throw 'Frontend asset build failed.' }
}

& php artisan serve

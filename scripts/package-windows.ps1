$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $projectRoot

$requiredFiles = @(
    'storage/app/ember/source/EMBER_Hotspots_Enriched_Evidence_v2.csv',
    'storage/app/ember/source/EMBER_AOI_10Provinsi_Sumatra_GAUL2025_v2.geojson',
    'storage/app/ember/source/sumatra_admin/village.ndjson',
    'storage/app/ember/output/nrt_621_collection4_final_verified.csv',
    'storage/app/ember/output/nrt_candidate_confidence_enriched.csv',
    'storage/app/ember/output/ember_collection4_authoritative_crosswalk.csv',
    'storage/app/ember/scripts/administrative_match_server.py',
    'storage/app/ember/scripts/raster_sample_server.py'
)

foreach ($relativePath in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $projectRoot $relativePath) -PathType Leaf)) {
        throw "Required runtime data is missing: $relativePath. Prepare the complete project/data folder before packaging."
    }
}

$rasterDirectory = Join-Path $projectRoot 'storage/app/ember/source/ember_mapbiomas_collection4'
$rasterNames = @(
    'ember_mapbiomas_collection4_2024_aoi_01.tif',
    'ember_mapbiomas_collection4_2024_aoi_02.tif',
    'ember_mapbiomas_collection4_2024_aoi_03.tif',
    'ember_mapbiomas_collection4_2024_aoi_04.tif',
    'ember_mapbiomas_collection4_2024_aoi_05.tif',
    'ember_mapbiomas_collection4_2024_aoi_06.tif',
    'ember_mapbiomas_collection4_2024_kepulauan_riau.tif',
    'ember_mapbiomas_collection4_2024_aoi_08.tif',
    'ember_mapbiomas_collection4_2024_aoi_09.tif',
    'ember_mapbiomas_collection4_2024_aoi_10.tif'
)

foreach ($rasterName in $rasterNames) {
    if (-not (Test-Path -LiteralPath (Join-Path $rasterDirectory $rasterName) -PathType Leaf)) {
        throw "Required MapBiomas raster is missing: $rasterName"
    }
}

$include = @(
    '.env.example', '.gitattributes', '.gitignore', 'artisan',
    'composer.json', 'composer.lock', 'package.json', 'package-lock.json',
    'phpunit.xml', 'vite.config.js', 'README.md', 'README_EMBER_FSI.md',
    'EMBER_Dokumentasi_Lengkap_Final.md', 'PACKAGE_MANIFEST.txt',
    'app', 'bootstrap', 'config', 'database', 'docs', 'public',
    'resources', 'routes', 'tests', 'scripts',
    'storage/app/ember/scripts',
    'storage/app/ember/source/EMBER_Hotspots_Enriched_Evidence_v2.csv',
    'storage/app/ember/source/EMBER_AOI_10Provinsi_Sumatra_GAUL2025_v2.geojson',
    'storage/app/ember/source/sumatra_admin',
    'storage/app/ember/source/ember_mapbiomas_collection4',
    'storage/app/ember/output/nrt_621_collection4_final_verified.csv',
    'storage/app/ember/output/nrt_candidate_confidence_enriched.csv',
    'storage/app/ember/output/ember_collection4_authoritative_crosswalk.csv'
)
$distDirectory = Join-Path $projectRoot 'dist'
New-Item -ItemType Directory -Path $distDirectory -Force | Out-Null
$archivePath = Join-Path $distDirectory 'EMBER-v2-portable.zip'
if (Test-Path -LiteralPath $archivePath) {
    Remove-Item -LiteralPath $archivePath -Force
}

$stageRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('EMBER-package-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stageRoot | Out-Null
try {
    foreach ($relativePath in $include) {
        $sourcePath = Join-Path $projectRoot $relativePath
        $stagePath = Join-Path $stageRoot $relativePath
        $parentPath = Split-Path -Parent $stagePath
        New-Item -ItemType Directory -Path $parentPath -Force | Out-Null
        Copy-Item -LiteralPath $sourcePath -Destination $stagePath -Recurse -Force
    }

    $stagedBuildDirectory = Join-Path $stageRoot 'public/build'
    if (Test-Path -LiteralPath $stagedBuildDirectory) {
        $resolvedStageRoot = [System.IO.Path]::GetFullPath($stageRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        $resolvedBuildDirectory = [System.IO.Path]::GetFullPath($stagedBuildDirectory)
        if (-not $resolvedBuildDirectory.StartsWith($resolvedStageRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw 'The staged frontend build resolved outside the temporary package folder.'
        }
        Remove-Item -LiteralPath $resolvedBuildDirectory -Recurse -Force
    }

    Get-ChildItem -LiteralPath $stageRoot -Recurse -Directory -Filter '__pycache__' |
        Remove-Item -Recurse -Force
    Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Filter '*.pyc' |
        Remove-Item -Force

    if (-not (Get-Command php -ErrorAction SilentlyContinue)) {
        throw 'PHP CLI is required to export the current application data into SQLite.'
    }
    $portableDatabasePath = Join-Path $stageRoot 'database/database.sqlite'
    & php (Join-Path $projectRoot 'scripts/export-portable-database.php') $portableDatabasePath
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $portableDatabasePath -PathType Leaf)) {
        throw 'Portable SQLite export failed; the package was not created.'
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::Open($archivePath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Get-ChildItem -LiteralPath $stageRoot -Recurse -File -Force | ForEach-Object {
            $entryName = $_.FullName.Substring($stageRoot.Length).TrimStart('\', '/').Replace('\', '/')
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip,
                $_.FullName,
                $entryName,
                [System.IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
        }
    }
    finally {
        $zip.Dispose()
    }
}
finally {
    $resolvedTempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
    $resolvedStageRoot = [System.IO.Path]::GetFullPath($stageRoot)
    if ($resolvedStageRoot.StartsWith($resolvedTempRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolvedStageRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Output "Package created: $archivePath"

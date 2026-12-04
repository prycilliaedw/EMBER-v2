<?php

declare(strict_types=1);

use Illuminate\Contracts\Console\Kernel as ConsoleKernel;
use Illuminate\Support\Facades\DB;

$projectRoot = dirname(__DIR__);
$targetPath = $argv[1] ?? null;

if (! is_string($targetPath) || trim($targetPath) === '') {
    fwrite(STDERR, "Usage: php scripts/export-portable-database.php <sqlite-output-path>\n");
    exit(2);
}

require $projectRoot.'/vendor/autoload.php';
$app = require $projectRoot.'/bootstrap/app.php';
$app->make(ConsoleKernel::class)->bootstrap();

$targetPath = str_replace('\\', '/', $targetPath);
$targetDirectory = dirname($targetPath);

if (! is_dir($targetDirectory) && ! mkdir($targetDirectory, 0777, true) && ! is_dir($targetDirectory)) {
    throw new RuntimeException('Unable to create the SQLite output directory.');
}

if (! is_file($targetPath) && ! touch($targetPath)) {
    throw new RuntimeException('Unable to create the SQLite output file.');
}

$source = DB::connection();
config(['database.connections.sqlite.database' => $targetPath]);
DB::purge('sqlite');

$childEnvironment = getenv();
$childEnvironment = is_array($childEnvironment) ? $childEnvironment : [];
$childEnvironment['DB_CONNECTION'] = 'sqlite';
$childEnvironment['DB_DATABASE'] = $targetPath;
$migrationProcess = proc_open(
    [PHP_BINARY, $projectRoot.'/artisan', 'migrate:fresh', '--force'],
    [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
    $migrationPipes,
    $projectRoot,
    $childEnvironment,
);

if (! is_resource($migrationProcess)) {
    throw new RuntimeException('Unable to start the SQLite migration process.');
}
fclose($migrationPipes[0]);
$migrationStdout = stream_get_contents($migrationPipes[1]);
$migrationStderr = stream_get_contents($migrationPipes[2]);
fclose($migrationPipes[1]);
fclose($migrationPipes[2]);
$migrationExitCode = proc_close($migrationProcess);
if ($migrationExitCode !== 0) {
    throw new RuntimeException(trim($migrationStderr) ?: trim($migrationStdout) ?: 'Unable to create the portable SQLite schema.');
}

$target = DB::connection('sqlite');
$targetTables = array_map(
    fn (object $table): string => (string) $table->name,
    $target->select("SELECT name FROM sqlite_master WHERE type = 'table'"),
);
if (! in_array('titik_lokasi', $targetTables, true) || ! in_array('migrations', $targetTables, true)) {
    throw new RuntimeException('The portable SQLite schema is incomplete.');
}
$excludedTables = [
    'cache',
    'cache_locks',
    'failed_jobs',
    'job_batches',
    'jobs',
    'migrations',
    'password_reset_tokens',
    'sessions',
    'users',
];
$sourceSchemaPrefix = $source->getDatabaseName().'.';
$tableNames = array_values(array_map(
    fn (string $name): string => substr($name, strlen($sourceSchemaPrefix)),
    array_filter(
        $source->getSchemaBuilder()->getTableListing(),
        fn (string $name): bool => str_starts_with($name, $sourceSchemaPrefix),
    ),
));
$copiedRows = 0;

$target->statement('PRAGMA foreign_keys = OFF');
foreach ($tableNames as $tableName) {
    if (in_array($tableName, $excludedTables, true)
        || ! in_array($tableName, $targetTables, true)) {
        continue;
    }

    $sourceColumns = $source->getSchemaBuilder()->getColumnListing($tableName);
    $quotedTableName = str_replace('"', '""', $tableName);
    $targetColumns = array_flip(array_map(
        fn (object $column): string => (string) $column->name,
        $target->select('PRAGMA table_info("'.$quotedTableName.'")'),
    ));
    $usableColumns = array_values(array_filter($sourceColumns, fn (string $column) => isset($targetColumns[$column])));

    if ($usableColumns === []) {
        continue;
    }

    $importBatch = function ($rows) use ($target, $tableName, $usableColumns, &$copiedRows): void {
        $payload = [];
        foreach ($rows as $row) {
            $record = array_intersect_key((array) $row, array_flip($usableColumns));
            $payload[] = $record;
        }
        foreach (array_chunk($payload, 20) as $batch) {
            $target->table($tableName)->insert($batch);
            $copiedRows += count($batch);
        }
    };

    if (in_array('id', $sourceColumns, true)) {
        $source->table($tableName)->orderBy('id')->chunkById(500, $importBatch);
    } else {
        $importBatch($source->table($tableName)->get());
    }
}
$target->statement('PRAGMA foreign_keys = ON');

fwrite(STDOUT, "Portable database created with {$copiedRows} records.\n");

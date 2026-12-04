<?php

namespace App\Console\Commands;

use App\Services\EmberStatisticsService;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;

class VerifyPortableData extends Command
{
    protected $signature = 'ember:verify-portable-data {--minimum=35606 : Minimum expected unique spatial total}';

    protected $description = 'Verify that the portable SQLite database and spatial datasets are connected.';

    public function handle(EmberStatisticsService $statistics): int
    {
        $connection = DB::connection();
        if ($connection->getDriverName() !== 'sqlite') {
            $this->error('The portable package must use SQLite. Current driver: '.$connection->getDriverName());
            return self::FAILURE;
        }

        if (! DB::getSchemaBuilder()->hasTable('titik_lokasi')) {
            $this->error('The titik_lokasi table is missing. Check DB_DATABASE in .env.');
            return self::FAILURE;
        }

        $locations = DB::table('titik_lokasi')
            ->whereNotNull('latitude')
            ->whereNotNull('longitude')
            ->orderBy('id')
            ->get();
        $dataset = $statistics->spatialDataset($locations, 'id');
        $composition = $dataset['composition'];
        $minimum = max(0, (int) $this->option('minimum'));
        $latestDate = DB::table('titik_lokasi')->max('date') ?: 'unavailable';

        $this->table(
            ['Data source', 'Records'],
            [
                ['Database points with coordinates', number_format($locations->count())],
                ['Historical source', number_format($composition['historical_total'])],
                ['API/NRT database records', number_format($composition['nonhistorical_database_total'])],
                ['Additional Collection 4 candidates', number_format($composition['candidate_additional_count'])],
                ['Unique spatial total', number_format($composition['total'])],
                ['Latest database date', $latestDate],
            ],
        );

        if ($composition['total'] < $minimum) {
            $this->error("Expected at least {$minimum} unique points, but only {$composition['total']} are connected.");
            return self::FAILURE;
        }

        $this->info('Portable database and dashboard datasets are connected.');
        return self::SUCCESS;
    }
}

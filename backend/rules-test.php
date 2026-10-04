<?php

// CLI-only deterministic rule tests. This file is never deployed.
if (PHP_SAPI !== 'cli') {
    exit;
}
define('PRESSURE_RULES_ONLY', true);
require __DIR__.'/index.php';
function check(bool $value, string $name): void
{
    if (!$value) {
        throw new RuntimeException($name);
    }echo "PASS $name\n";
}
$monday = strtotime('2026-10-05T00:00:00Z') * 1000;
check(season($monday) === $monday, 'Monday starts season');
check(season($monday - 1) === $monday - 604800000, 'Sunday remains previous season');
check(intervalError($monday - 1000, $monday + 1000, 2000, 0, 0, $monday + 5000) === 'season_boundary', 'crossing boundary rejected');
check(intervalError($monday - 2000, $monday, 2000, 0, 0, $monday + 5000) === null, 'end exactly on boundary accepted');
check(intervalError($monday, $monday + 1000, 1000, 0, $monday, $monday + 172800000) === null, '48h boundary accepted');
check(intervalError($monday, $monday + 1000, 1000, 0, $monday, $monday + 172800001) === 'invalid_interval', 'older than 48h rejected');
check(intervalError($monday, $monday + 1000, 1000, 0, $monday + 1, $monday + 5000) === 'invalid_interval', 'prejoin rejected');
check(category(['ramBytes' => 17179869184,'chip' => 'Apple M1 Pro']) === 'apple-pro-small', 'real hardware fixture');
check(category(['ramBytes' => 103079215104,'chip' => 'Apple M3 Max']) === 'apple-max-ultra-large', '96 GiB separate');
check(category(['ramBytes' => 17179869184,'chip' => 'future chip']) === null,'unknown hardware not guessed');

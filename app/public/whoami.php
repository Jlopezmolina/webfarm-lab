<?php
// Machine-readable diagnostics. Optional ?sleep=<ms> adds latency to this request.

declare(strict_types=1);
require __DIR__ . '/node.php';

$delay = apply_delay();
$info = node_info() + ['delay_ms' => $delay];

header('Content-Type: application/json');
echo json_encode($info, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES), "\n";

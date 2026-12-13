<?php
// Runs before every PHP script on the node (auto_prepend_file).
//
// 1. Metrics: count every request by status code in APCu, which is shared by all Apache
//    processes of the node. /metrics.php publishes the counters for Prometheus.
// 2. Drain mode (see `make drain`): while /tmp/drain exists, this node answers 503 to every
//    request without running it. nginx takes 503 as "try the next node"
//    (proxy_next_upstream http_503), so clients get their answer from another node and
//    never see the 503, and after two of them it stops sending traffic here for
//    fail_timeout. Requests already running finish normally.
//
// health.php (Docker's healthcheck) and metrics.php (Prometheus) are neither counted nor
// drained: a draining node is alive, only out of rotation.

declare(strict_types=1);

$script = basename($_SERVER['SCRIPT_FILENAME'] ?? '');
if ($script === 'health.php' || $script === 'metrics.php') {
    return;
}

if (function_exists('apcu_inc')) {
    register_shutdown_function(static function (): void {
        $code = http_response_code() ?: 200;
        apcu_inc('farm_requests_total:' . $code);
    });
}

if (is_file(sys_get_temp_dir() . '/drain')) {
    http_response_code(503);
    header('Retry-After: 5');
    header('Cache-Control: no-store');
    header('Content-Type: text/plain');
    echo "draining\n";
    exit;
}

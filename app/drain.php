<?php
// Drain mode (see `make drain`). Runs before every PHP script (auto_prepend_file).
//
// While /tmp/drain exists, this node answers 503 to every request without running it.
// nginx takes 503 as "try the next node" (proxy_next_upstream http_503), so clients get
// their answer from another node and never see the 503, and after two of them it stops
// sending traffic here for fail_timeout. Requests already running finish normally.
// health.php is exempt: a draining node is alive, just out of rotation.

declare(strict_types=1);

if (is_file(sys_get_temp_dir() . '/drain') && basename($_SERVER['SCRIPT_FILENAME'] ?? '') !== 'health.php') {
    http_response_code(503);
    header('Retry-After: 5');
    header('Cache-Control: no-store');
    header('Content-Type: text/plain');
    echo "draining\n";
    exit;
}

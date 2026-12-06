<?php
// Shared helpers: identify the node that is serving the request.

declare(strict_types=1);

/**
 * Container name (e.g. "webfarm-lab-app-2"), resolved once and cached.
 * Asks Docker's embedded DNS for the PTR record directly: gethostbyaddr() would
 * read /etc/hosts first, which only knows the container ID.
 */
function node_name(): string
{
    $cache = sys_get_temp_dir() . '/node-name';
    if (is_readable($cache)) {
        return trim((string) file_get_contents($cache));
    }
    $name = gethostname();
    $ptr = implode('.', array_reverse(explode('.', node_ip()))) . '.in-addr.arpa';
    $records = @dns_get_record($ptr, DNS_PTR);
    if (!empty($records[0]['target'])) {
        // Docker answers "<project>-app-<n>.<network>"; keep the container name only.
        $name = explode('.', $records[0]['target'])[0];
    }
    @file_put_contents($cache, $name);
    return $name;
}

function node_ip(): string
{
    return $_SERVER['SERVER_ADDR'] ?? gethostbyname(gethostname());
}

/** Artificial latency for this node, in ms (see `make slow`). Capped at 5 s. */
function node_delay_ms(): int
{
    $file = sys_get_temp_dir() . '/delay_ms';
    $ms = is_readable($file) ? (int) trim((string) file_get_contents($file)) : 0;
    return max(0, min($ms, 5000));
}

function apply_delay(): int
{
    $ms = node_delay_ms();
    if (isset($_GET['sleep'])) {
        $ms += max(0, min((int) $_GET['sleep'], 5000));
    }
    if ($ms > 0) {
        usleep($ms * 1000);
    }
    return $ms;
}

function node_info(): array
{
    return [
        'node'            => node_name(),
        'hostname'        => gethostname(),
        'ip'              => node_ip(),
        'pid'             => getmypid(),
        'server_software' => $_SERVER['SERVER_SOFTWARE'] ?? '',
        'php'             => PHP_VERSION,
        'time'            => date(DATE_ATOM),
        'client'          => [
            'remote_addr'       => $_SERVER['REMOTE_ADDR'] ?? '',
            'x_forwarded_for'   => $_SERVER['HTTP_X_FORWARDED_FOR'] ?? '',
            'x_forwarded_proto' => $_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '',
            'x_request_id'      => $_SERVER['HTTP_X_REQUEST_ID'] ?? '',
            'user_agent'        => $_SERVER['HTTP_USER_AGENT'] ?? '',
        ],
    ];
}

header('X-Backend: ' . node_name());
header('Cache-Control: no-store');

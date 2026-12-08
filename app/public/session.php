<?php
// A per-visitor counter kept in a PHP session. Sessions are files in this node's /tmp,
// so the counter only grows while the balancer keeps sending you to the same node.
// Try it with LB_ALGORITHM=round_robin and with LB_ALGORITHM=cookie.

declare(strict_types=1);
require __DIR__ . '/node.php';

// The browser sees this app under /farm/ (the balancer strips the prefix), so scope the
// session cookie there: WordPress at / never receives it.
ini_set('session.use_strict_mode', '1');   // ignore session IDs this node didn't issue
session_set_cookie_params([
    'path'     => '/farm/',
    'secure'   => true,
    'httponly' => true,
    'samesite' => 'Lax',
]);

$received = $_COOKIE[session_name()] ?? null;
session_start();

$_SESSION['visits'] = ($_SESSION['visits'] ?? 0) + 1;
$_SESSION['first_seen'] ??= date(DATE_ATOM);

header('Content-Type: application/json');
echo json_encode([
    'node'           => node_name(),
    'session_id'     => session_id(),
    // true when this node didn't know the session ID the browser sent and issued a new one
    'session_lost'   => $received !== null && $received !== session_id(),
    'visits'         => $_SESSION['visits'],
    'first_seen'     => $_SESSION['first_seen'],
    'cookies_received' => array_keys($_COOKIE),
], JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES), "\n";

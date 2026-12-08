<?php
// Human-friendly diagnostics: which backend served this request?

declare(strict_types=1);
require __DIR__ . '/node.php';

$delay = apply_delay();
$info = node_info();
$hue = hexdec(substr(md5($info['node']), 0, 4)) % 360;
$refresh = isset($_GET['refresh']) ? max(1, min((int) $_GET['refresh'], 60)) : 0;

function e(string $s): string
{
    return htmlspecialchars($s, ENT_QUOTES, 'UTF-8');
}
?>
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <?php if ($refresh): ?><meta http-equiv="refresh" content="<?= $refresh ?>"><?php endif; ?>
  <title>web farm · <?= e($info['node']) ?></title>
  <style>
    :root { --accent: hsl(<?= $hue ?> 65% 45%); }
    body { font: 16px/1.5 system-ui, sans-serif; margin: 0; background: #f6f7f9; color: #1d2330; }
    header { background: var(--accent); color: #fff; padding: 2rem; }
    header h1 { margin: 0; font-size: 2.25rem; font-family: ui-monospace, monospace; }
    header p { margin: .25rem 0 0; opacity: .9; }
    main { max-width: 52rem; margin: 0 auto; padding: 1.5rem; }
    table { width: 100%; border-collapse: collapse; background: #fff; border-radius: 6px; overflow: hidden; }
    th, td { text-align: left; padding: .5rem .75rem; border-bottom: 1px solid #e6e8ec; vertical-align: top; }
    th { width: 14rem; color: #5b6475; font-weight: 500; }
    td { font-family: ui-monospace, monospace; word-break: break-all; }
    nav a { margin-right: 1rem; color: var(--accent); }
  </style>
</head>
<body>
  <header>
    <h1><?= e($info['node']) ?></h1>
    <p>served this request · <?= e($info['ip']) ?></p>
  </header>
  <main>
    <nav>
      <a href="./">reload</a>
      <a href="?refresh=1">auto-refresh 1s</a>
      <a href="whoami.php">JSON</a>
      <a href="session.php">session counter</a>
      <a href="/lb-status">nginx status</a>
      <a href="/">WordPress</a>
    </nav>
    <h2>Backend</h2>
    <table>
      <tr><th>Container</th><td><?= e($info['node']) ?></td></tr>
      <tr><th>Hostname</th><td><?= e($info['hostname']) ?></td></tr>
      <tr><th>IP address</th><td><?= e($info['ip']) ?></td></tr>
      <tr><th>Worker PID</th><td><?= (int) $info['pid'] ?></td></tr>
      <tr><th>Server</th><td><?= e($info['server_software']) ?> · PHP <?= e($info['php']) ?></td></tr>
      <tr><th>Added latency</th><td><?= $delay ?> ms</td></tr>
      <tr><th>Time</th><td><?= e($info['time']) ?></td></tr>
    </table>
    <h2>Request as seen by the backend</h2>
    <table>
      <tr><th>REMOTE_ADDR (the balancer)</th><td><?= e($info['client']['remote_addr']) ?></td></tr>
      <tr><th>X-Forwarded-For</th><td><?= e($info['client']['x_forwarded_for']) ?></td></tr>
      <tr><th>X-Forwarded-Proto</th><td><?= e($info['client']['x_forwarded_proto']) ?></td></tr>
      <tr><th>X-Request-ID</th><td><?= e($info['client']['x_request_id']) ?></td></tr>
      <tr><th>User-Agent</th><td><?= e($info['client']['user_agent']) ?></td></tr>
    </table>
    <h2>Cookies your browser sent</h2>
    <table>
      <?php if (!$_COOKIE): ?>
      <tr><td>none (first visit, or the cookie's Path/Secure rules didn't match)</td></tr>
      <?php endif; ?>
      <?php foreach ($_COOKIE as $name => $value): ?>
      <tr><th><?= e((string) $name) ?></th><td><?= e((string) $value) ?></td></tr>
      <?php endforeach; ?>
    </table>
  </main>
</body>
</html>

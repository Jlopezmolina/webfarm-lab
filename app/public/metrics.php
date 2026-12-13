<?php
// Prometheus metrics of this node, in the text exposition format. Prometheus finds every
// node through Docker DNS and scrapes each one (monitoring/prometheus.yml).
// Counters live in APCu and start from zero when the container restarts; rate() copes.

declare(strict_types=1);
require __DIR__ . '/node.php';

header('Content-Type: text/plain; version=0.0.4');

$node = addcslashes(node_name(), "\\\"\n");

$counts = [];
if (class_exists('APCUIterator')) {
    foreach (new APCUIterator('/^farm_requests_total:/') as $entry) {
        $code = substr($entry['key'], strlen('farm_requests_total:'));
        $counts[$code] = (int) $entry['value'];
    }
}
// Publish code="200" from the start: a counter series that is born with a value already
// counted hides those first requests from rate() and increase() (new nodes after a scale).
$counts['200'] ??= 0;
ksort($counts);

echo "# HELP farm_requests_total PHP requests handled by this node, by status code (health checks and scrapes excluded).\n";
echo "# TYPE farm_requests_total counter\n";
foreach ($counts as $code => $value) {
    printf("farm_requests_total{node=\"%s\",code=\"%s\"} %d\n", $node, $code, $value);
}

echo "# HELP farm_node_draining 1 while the node is drained (make drain), 0 otherwise.\n";
echo "# TYPE farm_node_draining gauge\n";
printf("farm_node_draining{node=\"%s\"} %d\n", $node, is_file(sys_get_temp_dir() . '/drain') ? 1 : 0);

echo "# HELP farm_node_delay_ms Artificial latency added to every request (make slow).\n";
echo "# TYPE farm_node_delay_ms gauge\n";
printf("farm_node_delay_ms{node=\"%s\"} %d\n", $node, node_delay_ms());

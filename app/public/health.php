<?php
// Liveness for Docker's healthcheck. Stays 200 while draining: the node is alive, only
// out of rotation (see prepend.php).
header('Content-Type: text/plain');
header('Cache-Control: no-store');
echo is_file(sys_get_temp_dir() . '/drain') ? "ok (draining)\n" : "ok\n";

# webfarm-lab

[![ci](https://github.com/Jlopezmolina/webfarm-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/Jlopezmolina/webfarm-lab/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Reproducible web-farm playground: an nginx load balancer terminating TLS in front of
N Apache/PHP nodes and a WordPress + MariaDB site. One command brings it up.

It is a small, disposable environment for **learning and experimenting** with:

- **Load balancing**: round-robin, `least_conn`, `ip_hash` and sticky sessions by cookie,
  switchable at runtime.
- **Cookies and sessions**: watch `Set-Cookie`/`Cookie` travel and a PHP session survive
  (or not) depending on how requests are balanced.
- **Horizontal scaling**: add or remove backend nodes while traffic is flowing.
- **Failure handling**: kill a node, drain it gracefully or make it slow, and watch the
  balancer react.
- **TLS termination**: self-signed certificate generated on first start, HTTP → HTTPS redirect.
- **Reverse proxying a real app**: WordPress behind a proxy (`X-Forwarded-*`, canonical URLs).
- **Load testing**: ApacheBench with a per-node breakdown of who served what.
- **Metrics** (optional): Prometheus and a provisioned Grafana dashboard to watch all of the
  above live.

Everything is built from the Dockerfiles in this repository on top of official images
(`nginx`, `php`, `wordpress`, `mariadb`, `httpd` for `ab`). Nothing else is needed.

## Architecture

```mermaid
flowchart LR
    client([Browser / curl / ab]) -- "HTTPS :443<br/>HTTP :80 → 301" --> lb

    subgraph edge [network: webfarm-lab-edge]
        lb["<b>lb</b><br/>nginx 1.28<br/>TLS termination"]
        app1["app-1<br/>Apache + PHP"]
        app2["app-2<br/>Apache + PHP"]
        appN["app-N<br/>Apache + PHP"]
        wp["<b>wordpress</b><br/>Apache + PHP"]
    end

    subgraph data [network: webfarm-lab-data · internal]
        db[("<b>db</b><br/>MariaDB 11.4")]
    end

    lb -- "/farm/*<br/>round_robin · least_conn · ip_hash · cookie" --> app1 & app2 & appN
    lb -- "/*" --> wp
    wp --> db

    subgraph metrics [optional: make metrics]
        exporter["nginx-exporter"]
        prom["<b>prometheus</b>"]
        grafana["<b>grafana</b>"]
    end

    exporter -. "/lb-status" .-> lb
    prom -.-> exporter
    prom -. "/metrics.php" .-> app1 & app2 & appN
    grafana -.-> prom
```

| Path                         | Served by                    | What it is                                         |
| ---------------------------- | ---------------------------- | -------------------------------------------------- |
| `https://localhost/`         | `wordpress` → `db`           | A freshly installed WordPress site                 |
| `https://localhost/farm/`    | one of the `app` replicas    | Diagnostic page: which node served this request    |
| `https://localhost/farm/whoami.php` | one of the `app` replicas | The same information as JSON                    |
| `https://localhost/farm/session.php` | one of the `app` replicas | Visit counter kept in a PHP session (per node) |
| `https://localhost/lb-status`| `lb`                         | nginx `stub_status` connection counters            |
| `http://localhost:3000/`     | `grafana` (`make metrics`)   | "Web farm" dashboard, read-only without login      |
| `http://localhost:9090/`     | `prometheus` (`make metrics`)| Raw metrics and PromQL                             |

- The balancer finds backends through Docker's DNS (`server app:80 resolve`), so scaling
  the `app` service changes the pool without editing any config.
- MariaDB sits on an `internal` network: only WordPress can reach it.
- Every farm response carries `X-Backend` (container name) and `X-Upstream-Addr` (the IP
  nginx picked) headers.

## Quickstart

Requirements: Docker Engine with the Compose plugin (v2.20+), `make`, `curl`, `openssl`.
Ports 80 and 443 on `127.0.0.1` must be free (see [Troubleshooting](#troubleshooting)).

```sh
git clone https://github.com/Jlopezmolina/webfarm-lab.git
cd webfarm-lab
make up          # builds images, starts everything, installs WordPress
make smoke       # checks HTTPS, WordPress and that >1 node is serving
```

Then open:

- <https://localhost/> — WordPress (admin at `/wp-admin`, credentials in `.env`)
- <https://localhost/farm/?refresh=1> — reloads every second; watch the node change

Your browser will warn about the self-signed certificate; that is expected.

`make up` creates `.env` from [`.env.example`](.env.example) on first run. Edit it to change
ports, the number of nodes, the algorithm or the (example) passwords.

### Commands

| Command                       | What it does                                                         |
| ----------------------------- | -------------------------------------------------------------------- |
| `make up` · `make up N=5 ALG=least_conn` | Build and start the stack, install WordPress              |
| `make scale N=4`              | Change the number of backend nodes (live)                            |
| `make lb ALG=least_conn`      | Switch algorithm: `round_robin`, `least_conn`, `ip_hash` or `cookie` |
| `make bench`                  | Load test with `ab` and print the per-node distribution              |
| `make smoke`                  | End-to-end checks (used by CI)                                       |
| `make slow NODE=1 MS=200`     | Add 200 ms latency to node #1 (`MS=0` to reset)                      |
| `make drain NODE=2`           | Take node #2 out of rotation gracefully (`make undrain NODE=2`)      |
| `make failover`               | Kill a node, then drain one: every request must still answer 200     |
| `make metrics`                | Start Prometheus and Grafana (optional `metrics` profile)            |
| `make cert`                   | Copy the generated certificate to `./tls.crt` and show its details   |
| `make ps` · `make logs S=lb`  | Status and logs                                                      |
| `make down`                   | Stop and remove containers, keep data                                |
| `make clean`                  | Remove containers, volumes (DB, WordPress, certificate) and images   |

`N` and `ALG` only apply to that command; to make them stick, set `APP_REPLICAS` and
`LB_ALGORITHM` in `.env`.

`make bench` accepts `REQUESTS`, `CONCURRENCY` and `URL_PATH`, for example
`make bench REQUESTS=5000 CONCURRENCY=50 URL_PATH='/farm/whoami.php?sleep=20'`.
`COOKIE=name=value` sends that cookie with every request (one visitor instead of many).

## Suggested experiments

Numbers below come from a laptop run with 5 nodes; yours will differ, the shape should not.

### 1. Round-robin is fair, not smart

```sh
make scale N=5
make bench
```

```
==> Distribution across nodes (node that answered)
    webfarm-lab-app-4         400   20%  ##########
    webfarm-lab-app-5         400   20%  ##########
    webfarm-lab-app-2         400   20%  ##########
    webfarm-lab-app-1         400   20%  ##########
    webfarm-lab-app-3         400   20%  ##########
```

### 2. A slow node: round-robin vs least_conn

```sh
make slow NODE=1 MS=200
make bench REQUESTS=1000          # round_robin
make lb ALG=least_conn
make slow NODE=1 MS=200           # recreating lb doesn't touch nodes; re-run to be sure
make bench REQUESTS=1000
```

Round-robin keeps sending 20 % of the traffic to the slow node, and every request that
lands there waits 200 ms (~270 req/s). `least_conn` notices that node always has requests
in flight and routes around it (~410 req/s, the slow node got 0–1 % of requests).

Reset with `make slow NODE=1 MS=0`.

Also try `URL_PATH='/farm/whoami.php?sleep=50'` to make *every* request slow: with uniform
latency `least_conn` and round-robin converge again.

### 3. ip_hash and why it sends everything to one node

```sh
make lb ALG=ip_hash
make bench
```

All requests land on a single node. `ip_hash` keys on the client address, and here every
request comes from the same place. nginx also hashes only the first three octets of an
IPv4 address, so a whole `/24` sticks to the same backend. That is session affinity, not
load balancing; compare it with sticky sessions done with cookies (next experiment).

### 4. Sticky sessions with a cookie

HTTP is stateless: each request stands alone. Cookies are how a server makes a browser
carry a bit of state back on every request, and they are the usual way to keep one user on
one node. Two cookies take part here:

- `farm_sid`, set by **the balancer** (`LB_ALGORITHM=cookie`) to pick the node.
- `PHPSESSID`, set by **the app** to find the user's session, a file in *that node's* `/tmp`.

**Step 1: the cookie is born in a response.** Ask without cookies and read the headers:

```sh
make lb ALG=cookie
curl -ks -D - -o /dev/null https://localhost/farm/whoami.php | grep -iE 'set-cookie|x-backend|x-request-id'
```

```
x-backend: webfarm-lab-app-2
x-request-id: 709036d609a798e4909c9eaf698749ad
set-cookie: farm_sid=709036d609a798e4909c9eaf698749ad; Path=/farm/; Secure; HttpOnly; SameSite=Lax
```

`Set-Cookie` is the server saying "store this and send it back". Its attributes are the
rules the *client* applies when deciding whether to send it:

| Attribute         | Meaning                                                                    |
| ----------------- | -------------------------------------------------------------------------- |
| `Path=/farm/`     | Only sent for URLs under `/farm/`: WordPress at `/` never sees it          |
| `Secure`          | Only sent over HTTPS                                                       |
| `HttpOnly`        | Not readable from JavaScript (`document.cookie`), only sent with requests  |
| `SameSite=Lax`    | Not sent on cross-site subrequests (images, forms POSTed from other sites) |
| no `Max-Age`/`Expires` | A *session cookie*: the browser forgets it when it closes            |

There is no `Domain`, so it is a *host-only* cookie: sent back to `localhost` only.

**Step 2: the client sends it back in a request.** curl only does that with a cookie jar
(`-c` writes it, `-b` reads it):

```sh
rm -f jar.txt
for i in 1 2 3 4 5; do
  curl -ks -c jar.txt -b jar.txt -D - -o /dev/null https://localhost/farm/whoami.php | grep -i x-backend
done
cat jar.txt          # the jar: host, path, secure flag, expiry (0 = session), name, value
```

Every request now carries `Cookie: farm_sid=...` and lands on the same node. nginx hashes
that value (`hash $cookie_farm_sid`) to choose the node. A first-time visitor has no cookie
yet, so it is hashed on the request ID instead; that same ID is what it receives in
`Set-Cookie`, which is why its *first* request already lands on its node. The value is
opaque: it doesn't name the node, and a made-up value works too
(`curl -ks -b farm_sid=alice ...`).

**Step 3: why it matters, a session that lives on one node.**

```sh
for alg in round_robin cookie; do
  make lb ALG=$alg; rm -f jar.txt
  for i in 1 2 3 4 5; do curl -ks -c jar.txt -b jar.txt https://localhost/farm/session.php \
    | grep -E '"(node|visits|session_lost)"' | tr -d '\n '; echo; done
done
```

```
"node":"webfarm-lab-app-2","session_lost":false,"visits":1,
"node":"webfarm-lab-app-3","session_lost":true,"visits":1,     <- round_robin: every hop
"node":"webfarm-lab-app-1","session_lost":true,"visits":1,        lands on a node that has
...                                                               never seen the session
"node":"webfarm-lab-app-3","session_lost":false,"visits":1,
"node":"webfarm-lab-app-3","session_lost":false,"visits":2,    <- cookie: same node, the
"node":"webfarm-lab-app-3","session_lost":false,"visits":3,       session keeps growing
```

With round-robin the browser does send `PHPSESSID`, but the next node has no file for it
and (with `session.use_strict_mode`) issues a new one: in a real app, that is a user being
logged out on every click.

**In a browser**: open <https://localhost/farm/>, then DevTools → *Application* (Chrome) or
*Storage* (Firefox) → *Cookies*. The page itself lists the cookies the backend received.
Delete `farm_sid` and reload: you get a new one and possibly a new node.

**Load test.** `ab` keeps no cookies, so `make bench` looks like 2000 different visitors
and spreads evenly; `make bench COOKIE=farm_sid=alice` is one visitor and goes to one node.

**Limits worth knowing.**

- Stickiness ends when the pool changes. `make scale N=5`, then repeat step 2: many cookies
  now map to a different node (plain `hash` rehashes most keys when a node is added or
  removed). nginx's `hash ... consistent` would move only about 1/N of them, but with
  `server ... resolve` nginx 1.28 OSS silently falls back to round-robin, so it isn't used.
- If a client's node dies, its cookie is hashed to a live node: requests keep working, the
  session on the dead node is gone. Sticky sessions are a convenience, not a substitute for
  shared session storage (Redis, the database) when sessions matter.

### 5. Scale while under load

In one terminal run `make bench REQUESTS=50000 CONCURRENCY=20`; in another,
`make scale N=8` and then `make scale N=2`. New nodes start receiving traffic after the
reload (and within the 5 s DNS TTL even without it); removed nodes stop receiving it.

### 6. Kill a node

```sh
docker kill webfarm-lab-app-2
for i in $(seq 20); do
  curl -ks -o /dev/null -w '%{http_code} %header{x-farm-retry}\n' https://localhost/farm/whoami.php
done
docker start webfarm-lab-app-2
```

All requests still return `200`, though the first ones after the kill can take up to 2 s: nginx
tries the dead node, gives up after `proxy_connect_timeout` (2 s), retries on the next node
(`proxy_next_upstream`) and marks the dead one as failed for 5 s (`max_fails=2
fail_timeout=5s`).

Sometimes a line reads `200 1`: that response carried `X-Farm-Retry: 1`. That request hit a race: Docker DNS
stopped returning the dead node, and nginx swapped the pool (it re-resolves every 5 s)
while the request was still waiting on that node. nginx 1.28 will not pick another peer
from a pool that changed under a request; it gives up with `no live upstreams` and a 502,
even though other nodes are up. The `/farm/` location catches that 502 and retries once,
for `GET` and `HEAD` only, from `@farm_retry`, which starts over with the new pool. Without
it, about half of the kills in our runs cost one client a 502. `make failover` repeats the kill and
checks that every request answers 200.

### 7. Drain a node before stopping it

Killing a node is the unplanned case. For maintenance you want the opposite: stop sending
it new requests, let the ones in flight finish, then stop it.

```sh
make bench REQUESTS=20000 CONCURRENCY=10 URL_PATH='/farm/whoami.php?sleep=20' &
make drain NODE=3          # node 3 answers 503 to everything new
docker stop webfarm-lab-app-3
wait
```

```
Complete requests:      20000
Failed requests:        0
...
 100%   2022 (longest request)

==> Distribution across nodes (node that answered)
    webfarm-lab-app-2        9680   48%  ########################
    webfarm-lab-app-1        9680   48%  ########################
    webfarm-lab-app-3         640    3%  #
    5 request(s) were retried on another node
```

No request fails (this run: 3 nodes, node 3 drained 5 s in and stopped 10 s later). A drained node answers `503` before running any PHP
(`app/prepend.php`, loaded with `auto_prepend_file`). nginx treats a 503 like a dead node
(`proxy_next_upstream ... http_503`): it sends the request to another node, so the client
never sees the 503, and after two of them it leaves the node alone for `fail_timeout`
(5 s). Every 5 s one request probes it again, gets a 503 and is retried; that is the
"retried" line. `docker stop` then sends Apache `SIGWINCH`, a graceful stop that lets
requests in progress finish. The ~2 s longest request is one that tried the stopped node
before nginx re-resolved the pool and waited out `proxy_connect_timeout`; it still got its
`200` from another node.

To bring the node back: `docker start webfarm-lab-app-3 && make undrain NODE=3`. The drain
flag lives in the container (`/tmp/drain`), so it survives `docker stop`/`start` and only
goes away with `make undrain` or when the node is recreated.

Things to notice:

- `docker compose ps` still shows the node `healthy`: `health.php` is exempt from the
  drain, because the node is alive, just out of rotation.
- Only idempotent requests are retried. A `POST` to a draining node gets the 503; that is
  correct, nginx cannot know whether replaying it is safe.
- With `LB_ALGORITHM=cookie`, clients pinned to the drained node move to another one and
  lose their PHP session. Draining avoids errors, not session loss: that needs shared
  session storage.

### 8. Inspect TLS

```sh
make cert
openssl s_client -connect localhost:443 -servername localhost </dev/null 2>/dev/null | head -20
curl -v https://localhost/ --cacert tls.crt -o /dev/null   # trusted: no -k needed
```

The certificate (ECDSA P-256, valid one year, SANs `localhost`, `lb`, `127.0.0.1`) lives in
the `certs` volume and is regenerated when it is about to expire or after `make clean`.

### 9. Look at what the backend sees

Open <https://localhost/farm/>: `REMOTE_ADDR` is the balancer, the real client is in
`X-Forwarded-For`, and `X-Request-ID` matches the header nginx returned to you. Change
`lb/templates/lab.conf.template`, run `docker compose up -d --build lb` and observe.

### 10. Watch it all in Grafana

```sh
make metrics       # nginx exporter, Prometheus and Grafana, next to the running stack
```

Open <http://localhost:3000/>; the "Web farm" dashboard is the home page and needs no login
(log in with `GRAFANA_ADMIN_USER`/`GRAFANA_ADMIN_PASSWORD` from `.env` to edit). Then, in a
terminal, put the farm under load and poke it:

```sh
make bench REQUESTS=40000 CONCURRENCY=10 URL_PATH='/farm/whoami.php?sleep=10' &
make slow NODE=1 MS=20      # "Artificial delay per node" jumps
make drain NODE=3           # node 3 falls to zero, turns orange in "Node state"
make undrain NODE=3
make scale N=5              # two new lines appear within seconds, no config change
make lb ALG=least_conn      # with node 1 still slow, watch its share shrink
```

- **Requests served per node** and **Traffic share** come from each node's own counters
  (`/farm/metrics.php`, kept in APCu). Prometheus finds the nodes through Docker DNS
  (`dns_sd_configs` on `app`, see [`monitoring/prometheus.yml`](monitoring/prometheus.yml)),
  the same way nginx does, so scaled nodes are scraped automatically.
- **Non-2xx answers per node** shows a drained node's `503`s: the requests nginx probed it
  with and then retried elsewhere. Clients still got `200`.
- **Balancer requests/s** and **connections** come from nginx's `stub_status`, through the
  exporter.

To explore on your own, open <http://localhost:9090/> and try
`sum by (node) (rate(farm_requests_total{code="200"}[30s]))` or
`rate(nginx_http_requests_total[30s])`. `make down` stops the metrics services too;
their data lives in the `prometheus_data` and `grafana_data` volumes until `make clean`.

## Repository layout

```
.
├── compose.yaml                 # the whole stack
├── Makefile                     # entry point: make help
├── .env.example                 # ports, replicas, algorithm, example passwords
├── lb/                          # nginx image
│   ├── nginx.conf
│   ├── templates/lab.conf.template   # upstreams + servers (envsubst at start)
│   ├── snippets/                # /farm/ proxy settings and its retry, /lb-status
│   └── entrypoint.d/            # generate certificate, render balancing directive
├── app/                         # Apache/PHP backend image
│   ├── prepend.php              # request counters and drain mode, before every script
│   └── public/                  # diagnostic page, whoami.php, metrics.php, health.php
├── wordpress/setup.sh           # unattended WordPress install (wp-cli)
├── monitoring/                  # Prometheus config, Grafana datasource and dashboard
├── scripts/
│   ├── bench.sh                 # ab + per-node distribution
│   ├── check-metrics.sh         # Prometheus targets, per-node data, Grafana
│   ├── failover.sh              # kill and drain a node, expect no errors
│   └── smoke.sh                 # end-to-end checks
└── .github/workflows/ci.yml     # lint, start the stack, smoke, scale, failover, metrics, bench
```

## Troubleshooting

**`bind: address already in use` on port 80 or 443.** Something on the host already listens
there (a local Apache or nginx, another stack). Change the ports in `.env`:

```sh
HTTP_PORT=8080
HTTPS_PORT=8443
SITE_URL=https://localhost:8443   # WordPress needs the public URL, port included
```

and run `make clean && make up` (WordPress stores its URL at install time).

**Browser certificate warning.** Expected with a self-signed certificate. Accept it, or run
`make cert` and import `tls.crt` into your browser/OS trust store.

**WordPress redirects to the wrong URL or port.** `SITE_URL` must match how you reach the
site. After changing it, `make clean && make up`.

**Right after `docker compose up --build`, all farm traffic goes to one node for a few
seconds.** Recreated nodes get new IPs and nginx keeps the old DNS answers for up to 5 s
(`resolver ... valid=5s`), marking stale addresses as failed meanwhile. Wait a few seconds
or run `docker compose exec lb nginx -s reload`. `make scale` reloads for you.

**`make lb` or `make up` fails with `lb is unhealthy`.** Check `make logs S=lb`. Typical
causes: an invalid `LB_ALGORITHM` in `.env`, or a syntax error after editing the nginx
template (`docker compose exec lb nginx -t`).

**`permission denied ... docker.sock`.** Your user cannot talk to Docker. Add it to the
`docker` group (`sudo usermod -aG docker $USER`, then log in again) or use rootless Docker.

**`make slow` "stopped working".** The delay lives inside the container, so it resets when
nodes are recreated (`make up` after a rebuild, `make scale` down and up again).

**Port 3000 or 9090 already in use (`make metrics`).** Set `GRAFANA_PORT` or
`PROMETHEUS_PORT` in `.env`.

**A Grafana panel says "No data".** Prometheus needs two scrapes (10 s) before `rate()`
has anything, and the per-node panels only move with farm traffic: run `make bench`.

**Start from scratch.** `make clean && make up` removes the database, WordPress files, the
certificate and the locally built images.

## Security note

This is a lab. The passwords in `.env.example` are placeholders, the certificate is
self-signed, `/lb-status` is open to private networks, Prometheus has no authentication,
Grafana lets anyone who reaches it view dashboards, and all ports bind to `127.0.0.1` by
default. Do not expose it to the internet as is.

## License

[MIT](LICENSE)

# webfarm-lab

[![ci](https://github.com/Jlopezmolina/webfarm-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/Jlopezmolina/webfarm-lab/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Reproducible web-farm playground: an nginx load balancer terminating TLS in front of
N Apache/PHP nodes and a WordPress + MariaDB site. One command brings it up.

It is a small, disposable environment for **learning and experimenting** with:

- **Load balancing**: round-robin, `least_conn` and `ip_hash`, switchable at runtime.
- **Horizontal scaling**: add or remove backend nodes while traffic is flowing.
- **Failure handling**: kill a node or make it slow and watch the balancer react.
- **TLS termination**: self-signed certificate generated on first start, HTTP → HTTPS redirect.
- **Reverse proxying a real app**: WordPress behind a proxy (`X-Forwarded-*`, canonical URLs).
- **Load testing**: ApacheBench with a per-node breakdown of who served what.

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

    lb -- "/farm/*<br/>round_robin · least_conn · ip_hash" --> app1 & app2 & appN
    lb -- "/*" --> wp
    wp --> db
```

| Path                         | Served by                    | What it is                                         |
| ---------------------------- | ---------------------------- | -------------------------------------------------- |
| `https://localhost/`         | `wordpress` → `db`           | A freshly installed WordPress site                 |
| `https://localhost/farm/`    | one of the `app` replicas    | Diagnostic page: which node served this request    |
| `https://localhost/farm/whoami.php` | one of the `app` replicas | The same information as JSON                    |
| `https://localhost/lb-status`| `lb`                         | nginx `stub_status` connection counters            |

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
| `make lb ALG=least_conn`      | Switch algorithm: `round_robin`, `least_conn` or `ip_hash`           |
| `make bench`                  | Load test with `ab` and print the per-node distribution              |
| `make smoke`                  | End-to-end checks (used by CI)                                       |
| `make slow NODE=1 MS=200`     | Add 200 ms latency to node #1 (`MS=0` to reset)                      |
| `make cert`                   | Copy the generated certificate to `./tls.crt` and show its details   |
| `make ps` · `make logs S=lb`  | Status and logs                                                      |
| `make down`                   | Stop and remove containers, keep data                                |
| `make clean`                  | Remove containers, volumes (DB, WordPress, certificate) and images   |

`N` and `ALG` only apply to that command; to make them stick, set `APP_REPLICAS` and
`LB_ALGORITHM` in `.env`.

`make bench` accepts `REQUESTS`, `CONCURRENCY` and `URL_PATH`, for example
`make bench REQUESTS=5000 CONCURRENCY=50 URL_PATH='/farm/whoami.php?sleep=20'`.

## Suggested experiments

Numbers below come from a laptop run with 5 nodes; yours will differ, the shape should not.

### 1. Round-robin is fair, not smart

```sh
make scale N=5
make bench
```

```
==> Distribution across nodes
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
load balancing; compare it with sticky sessions done with cookies.

### 4. Scale while under load

In one terminal run `make bench REQUESTS=50000 CONCURRENCY=20`; in another,
`make scale N=8` and then `make scale N=2`. New nodes start receiving traffic after the
reload (and within the 5 s DNS TTL even without it); removed nodes stop receiving it.

### 5. Kill a node

```sh
docker kill webfarm-lab-app-2
for i in $(seq 20); do curl -ks -o /dev/null -w '%{http_code} ' https://localhost/farm/whoami.php; done
docker start webfarm-lab-app-2
```

All requests still return `200`: nginx retries on the next node (`proxy_next_upstream`)
and marks the dead one as failed for 5 s (`max_fails=2 fail_timeout=5s`).

### 6. Inspect TLS

```sh
make cert
openssl s_client -connect localhost:443 -servername localhost </dev/null 2>/dev/null | head -20
curl -v https://localhost/ --cacert tls.crt -o /dev/null   # trusted: no -k needed
```

The certificate (ECDSA P-256, valid one year, SANs `localhost`, `lb`, `127.0.0.1`) lives in
the `certs` volume and is regenerated when it is about to expire or after `make clean`.

### 7. Look at what the backend sees

Open <https://localhost/farm/>: `REMOTE_ADDR` is the balancer, the real client is in
`X-Forwarded-For`, and `X-Request-ID` matches the header nginx returned to you. Change
`lb/templates/lab.conf.template`, run `docker compose up -d --build lb` and observe.

## Repository layout

```
.
├── compose.yaml                 # the whole stack
├── Makefile                     # entry point: make help
├── .env.example                 # ports, replicas, algorithm, example passwords
├── lb/                          # nginx image
│   ├── nginx.conf
│   ├── templates/lab.conf.template   # upstreams + servers (envsubst at start)
│   └── entrypoint.d/            # generate certificate, render balancing directive
├── app/                         # Apache/PHP backend image
│   └── public/                  # diagnostic page, whoami.php, health.php
├── wordpress/setup.sh           # unattended WordPress install (wp-cli)
├── scripts/
│   ├── bench.sh                 # ab + per-node distribution
│   └── smoke.sh                 # end-to-end checks
└── .github/workflows/ci.yml     # lint, start the stack, smoke, scale, bench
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

**Start from scratch.** `make clean && make up` removes the database, WordPress files, the
certificate and the locally built images.

## Security note

This is a lab. The passwords in `.env.example` are placeholders, the certificate is
self-signed, `/lb-status` is open to private networks, and ports bind to `127.0.0.1` by
default. Do not expose it to the internet as is.

## License

[MIT](LICENSE)

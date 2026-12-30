# Options Execution Engine

[![CI](https://github.com/Yokai-2510/options-execution-engine/actions/workflows/ci.yml/badge.svg)](https://github.com/Yokai-2510/options-execution-engine/actions/workflows/ci.yml)
![Python 3.12](https://img.shields.io/badge/Python-3.12-3776AB)
![FastAPI](https://img.shields.io/badge/API-FastAPI-009688)
![React 18 and TypeScript](https://img.shields.io/badge/React_18-TypeScript-3178C6)
[![470 pytest tests](https://img.shields.io/badge/pytest-470_tests-26734D)](tests/)
[![MIT License](https://img.shields.io/badge/license-MIT-475569)](LICENSE)

An automated execution engine for the opening minutes of NSE options trading.<br>
It ranks stocks after pre-open settlement, watches selected options and acts on the first qualifying uptick.<br>
Once armed, it handles entries, fills and exits automatically while an operator monitors the session in a live console.

**[Architecture case study](docs/ARCHITECTURE_DECISIONS.md)** · [Live demo (planned)](https://options-execution-engine.pages.dev) · [Integration tests](tests/test_integration.py)

## From tick to position

```mermaid
flowchart TD
    K[KiteTicker] -->|Ticks| F[Trigger]
    F -->|Intent| E[Limit orders]
    F -->|Batches| R[Recorder]
    B[Rate limiter] --> E
    E -->|Orders| P[Position book]
    K -->|Fills| P
    S[REST poll] --> P
    P --> X[Exit manager]
    X -->|Exit intent| E
    P --> A[FastAPI]
    A <--> C[React console]
```

One KiteTicker WebSocket carries ticks and order updates. The trigger queues order intents without I/O, targeting under 50 µs per batch. A separate thread records ticks as NDJSON with optional Zstandard compression.

The executor reprices marketable LIMIT orders after incomplete IOC fills and retries price protection rejections. The local budget allows 10 orders per second, 400 per minute and 5,000 per day. FastAPI serves the React console over REST and WebSocket.

- **A bounded watchlist.** The [universe builder](backend/engine/universe.py) buffers candidates near the ranking cutoff. The example targets 2,400 subscriptions under a 3,000-instrument configuration ceiling.
- **A clock-bound entry window.** A late restart cannot reopen the morning window. [Daily-cycle tests](tests/test_daily_cycle.py) exercise restarts and consecutive sessions.
- **A failed poll is different from an empty book.** A broker timeout leaves local positions intact. A confirmed empty snapshot can reconcile an external close.
- **Explicit simulation.** Kite supplies data. The [executor](backend/engine/executor.py) uses `trading_mode.mode` to select simulated fills. Keep it set to `paper` during evaluation.

## Dashboard Preview

The dashboard tracks session state, open positions and order events. Screenshots of the dashboard and position detail will follow the hosted rollout.

## Quick start

### Run the tests without broker credentials

```sh
git clone https://github.com/Yokai-2510/options-execution-engine.git
cd options-execution-engine
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python -m pytest
```

On Windows PowerShell, use `py -3.12 -m venv .venv` and `.\.venv\Scripts\Activate.ps1` for the environment steps.

### Start a paper session

Copy the templates once on a fresh checkout. Both local files are ignored by Git.

```sh
cp config/config.example.json config/config.json
cp config/credentials.example.json config/credentials.json
python -c "import secrets; print(secrets.token_hex(32))"
```

Set `api.auth_token` in `config/config.json` to the generated value. Keep the default loopback host and paper mode. Fill in your Kite credentials locally for the feed. **Paper mode still authenticates with Kite.** The `trade_broker` field alone does not enable simulation.

```sh
python backend/main.py --once
```

Check [API health](http://127.0.0.1:8080/api/v1/health). In a second terminal from the repository root, run the console with Node.js and npm.

```sh
cd frontend && npm ci && npm run dev
```

Open [localhost:5173](http://localhost:5173) and use the advanced token option. See [frontend deployment](frontend/README.md) for Cloudflare Pages.

### Docker alternative

After configuring the two local files above, stop any native backend. Run from the root with Docker Compose v2.

```sh
docker compose up --build
```

Compose mounts the files read-only and prepares a container-local copy with the API bound to all container interfaces. Only host loopback port 8080 is published. Configuration changes inside the container reset on restart. Tick data and logs use named volumes. On Linux, grant UID 10001 read access to both inputs without making them world-readable.

## Repository layout

```text
backend/             Engine, Kite adapter, API and configuration
config/              Example settings and credential templates
deploy/              Caddy and systemd deployment examples
docs/                Case study and engineering specifications
frontend/            React operator console
tests/               Unit, lifecycle and API integration tests
.github/workflows/ci.yml
Dockerfile
docker-compose.yml
wrangler.jsonc       Cloudflare Workers static assets
```

## Documentation index

| Document | What it covers |
| --- | --- |
| [Opening-Minute First-Tick Momentum](docs/STRATEGY_SPEC.md) | Session clock, contract selection, trigger, order retries and exits |
| [Architecture decisions](docs/ARCHITECTURE_DECISIONS.md) | Current behavior, failure cases and trade-offs |
| [01 · Implementation plan](docs/01_IMPLEMENTATION_PLAN.md) | Original scope and constraints |
| [02 · System design](docs/02_SYSTEM_DESIGN_AND_INTERFACES.md) | Threads, contracts and proposed adapters |
| [03 · Build specification](docs/03_BUILD_SPEC.md) | Algorithms and test vectors |
| [04 · Developer setup](docs/04_DEVELOPER_SETUP_GUIDE.md) | Host provisioning, TLS and operations |
| [05 · Frontend brief](docs/05_FRONTEND_BRIEF.md) | Screen designs and sample payloads |

[MIT License](LICENSE) · Copyright 2026 Eshaan Sharma

# Case study · Executing the opening tick

## The problem

I built a Python engine for the opening minutes of NSE options trading. It has to rank underlying stocks, watch multiple strikes, act on the first qualifying uptick and manage the resulting exposure while an operator watches a browser console.

The hard part is deciding what the engine knows. A tick is evidence of a price change. An order acknowledgement is evidence of a request. Only a fill changes exposure. I used those boundaries to decide which work could wait and which state needed a second source of truth.

**Example session, IST** · 09:09 rank the underlying stocks → 09:09:30 subscribe shortlisted chains → 09:15 evaluate entries inside the configured window → reconcile and manage exits.

## Design priorities

An opening trade has two different timing constraints. A tick must be evaluated before slower work gets in the way. An order must be accounted for even if the connection drops before its fill arrives. The engine handles those constraints on different paths.

## 1. Share the stream and reconcile the book

One [KiteTicker](../backend/brokers/kite/ticker.py) delivers market ticks and `on_order_update` events. A fill can therefore reach the [position book](../backend/engine/positions.py) without waiting for a poll. The trade-off is a shared failure point. A reconnect can hide a fill, and an operator can close a position outside the engine. The monitor reconciles against REST positions, with a two-second poll interval in the [example configuration](../config/config.example.json).

## 2. Keep I/O out of the tick callback

The [feed](../backend/engine/feed.py) timestamps a batch, queues recording work, updates the in-memory view and evaluates armed contracts. An entry signal crosses a `SimpleQueue` to the executor. Disk writes and network calls stay off that path. **Under 50 µs per batch is a design target**. It excludes broker round trips and has no published percentile benchmark. The unbounded intent queue trades blocking for potential backlog when execution falls behind.

## 3. Put a price boundary on urgency

The [executor](../backend/engine/executor.py) uses marketable LIMIT prices to handle stock-option MARKET restrictions. A buy rounds up to the tick and a sell rounds down. Immediate-or-cancel (IOC) can leave quantity unfilled, so the executor reprices remaining quantity from the in-memory book. A limit price protection (LPP) rejection takes a separate path inside the reported band. Bounded retries and the [order budget](../backend/brokers/kite/ratelimit.py) can leave an entry incomplete. That outcome is explicit.

## 4. Separate selection from the entry signal

The example schedule snapshots underlying settlement at 09:09 IST and subscribes to option chains at 09:09:30. Waiting for settlement focuses the subscription budget on strikes near the opening price. Buffered candidates absorb some rank changes at the cost of extra subscriptions.

The design uses previous close as the option reference because the options lack a pre-open trade. The [trigger](../backend/engine/trigger.py) compares consecutive prices **for the same strike**. A move from ₹98 to ₹99 can qualify even if yesterday’s close was ₹100. See the [trigger tests](../tests/test_trigger.py).

## 5. Separate data access from order routing

The [registry](../backend/brokers/registry.py) accepts Zerodha for data and Zerodha or paper for execution. The running [application](../backend/app.py) logs into Kite directly. **Keep `trading_mode.mode` set to `paper` for simulation.** The executor checks that flag independently of `trade_broker`. The split also defines how to add another adapter. Match contracts by underlying, expiry, strike and option type, then use the destination broker’s identifiers. A missing match fails closed. Upstox appears in the [design study](02_SYSTEM_DESIGN_AND_INTERFACES.md) only.

## 6. Anchor the entry window to the exchange clock

A restart at 09:51 must never create another opening opportunity. The [scheduler](../backend/engine/scheduler.py) validates transitions from pre-open through management and end-of-day. The [application](../backend/app.py) computes the deadline from the scheduled open, converts the remaining interval to a monotonic deadline and disarms if the window has elapsed. The example allows entries from one second after 09:15 until the 180-second deadline.

I kept the session date separate from the process lifetime. The service can idle overnight and reset its arming state for another trading day. [Daily-cycle tests](../tests/test_daily_cycle.py) cover late starts, weekends, consecutive days and failed premarket preparation.

## 7. Decide direction once, then choose the contract

Several strikes of the same underlying can tick up almost together. Treating every tick as a separate opportunity could open competing positions. The feed records which underlying has already fired. The position book also checks the underlying before admitting new exposure.

[Strike selection](../backend/engine/strike_select.py) separates the side from the contract. The simplest mode buys the strike that fired. Automatic mode considers spread, depth, open interest and volume. Custom mode applies an offset from at-the-money. Moving this choice out of the callback keeps ranking work away from unrelated incoming ticks. The cost is that the book can change between selection and execution.

## 8. Distinguish missing evidence from a confirmed close

Consider a position with a reported fill of 20 units. The next positions request times out. If the adapter converts the timeout to an empty list, reconciliation could mark those 20 units closed while the broker still holds them.

The application skips reconciliation on a failed fetch. A successful empty response can close a local position. The [integration suite](../tests/test_integration.py) tests both outcomes. The remaining risk is stale local state during an outage.

The [exit evaluator](../backend/engine/exits.py) accepts time as input and returns the first matching reason in priority order. Manual closes, stops, targets, trailing rules and time limits can overlap. One decision per evaluation makes the outcome reproducible in [unit tests](../tests/test_exits.py). The caller retains responsibility for execution and fill confirmation.

## 9. Record the evidence needed to explain a trade

I wanted to answer three questions after the open. What arrived? Which signal fired? What did the engine do next? The [recorder](../backend/engine/recorder.py) interleaves lifecycle events and ticks in hourly newline-delimited JSON files, with optional Zstandard compression. A separate writer owns serialization, rotation and disk checks.

This keeps storage latency out of the callback. An unbounded queue can grow if the writer stalls, and a crash can lose buffered records. These files support investigation. They do not guarantee durable replay of every broker event.

## 10. Keep the browser outside the execution loop

The [FastAPI service](../backend/api/server.py) handles commands and point-in-time reads. The [WebSocket hub](../backend/api/ws_push.py) sends snapshots followed by topic updates. A reconnecting client can request a fresh snapshot. Engine threads schedule broadcasts on the API event loop, so a signal does not wait for the browser to render.

The hub awaits sends sequentially within each broadcast. A slow browser can delay others. The declared backlog threshold is currently unused. I would test a deliberately stalled client before scaling the console beyond a small operator group.

The [React client](../frontend/src/lib/api.ts) is a static build. This lets the console deploy independently of the broker host. The cost is explicit API origins, TLS and build-time endpoint configuration. No operator secret belongs in the bundle.

## 11. Constrain changes while the engine is running

- **Configuration.** The [loader](../backend/config/loader.py) validates a merged patch before replacing in-memory state. The API restricts structural edits mid-session. Saving uses a temporary file and rename, so the directory must be writable for persistent edits. A failed disk save can still leave memory ahead of disk.
- **Access.** [Password hashes and signed sessions](../backend/api/auth.py) avoid a session database. Rotating the shared signing secret invalidates all sessions. This is a coarse revocation mechanism. The static token remains privileged.
- **Operations.** [Integration tests](../tests/test_integration.py) cover kill-switch confirmation, live-mode phase restrictions and closing positions. A successful command response alone cannot establish that a broker filled an order.

## What I verified

The Python 3.12 suite passed **470 tests**. The [paper lifecycle test](../tests/test_integration.py) exercises a position through the API, while the [daily-cycle suite](../tests/test_daily_cycle.py) checks that a late start cannot extend the entry window. The React console passed TypeScript checking and a production Vite build. These checks run without placing live orders.

## How I would validate the next release

| Failure to exercise | Evidence to collect |
|---|---|
| Burst of ticks during a slow disk write | Callback p50, p95 and p99 by batch size, queue depth and resident memory |
| Disconnect between partial fill and order update | Compare broker quantities with the local book before and after reconciliation |
| Stalled browser beside a healthy one | Per-client delivery lag, pending broadcasts and resync behavior |
| Conflicting paper and live settings | Reject contradictory settings before login and test that the broker placement method is never called |

These are proposed measurements and safeguards. The automated suite exercises local behavior with test doubles. It cannot establish exchange latency, live fill quality or profitability.

[Back to the overview](../README.md) · [Documentation index](README.md)

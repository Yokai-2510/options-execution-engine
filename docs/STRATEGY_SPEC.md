# Opening-Minute First-Tick Momentum

**Rank the stocks at settlement. Let the first option premium uptick choose the side and strike.** The engine buys a call (CE) or put (PE) and manages the long position until it closes. Rank determines eligibility. A gainer can produce a put signal and a loser can produce a call signal.

This describes the [application](../backend/app.py) with the [example configuration](../config/config.example.json). All times are IST. The example runs in paper mode with live Kite data.

## Session clock

The [scheduler](../backend/engine/scheduler.py) advances one phase per check, roughly every 500 ms. These are scheduled thresholds. Work such as broker login can delay a transition. Weekends are skipped. There is no exchange holiday calendar.

| Time | What happens |
| --- | --- |
| 08:45 | Authenticate, load instrument masters and Nifty 50 membership, check the subscription budget and start execution workers. |
| 08:55 | Start recording. Connect one KiteTicker socket for ticks and order updates. Wave 1 subscribes to equities and enabled index spots in QUOTE mode. |
| 09:00–09:08 | Track the pre-open auction. Recording continues past 09:08. Options join in wave 2. |
| 09:09 | Take a REST snapshot of the stocks. Rank them and split the shortlist into eligible and buffer names. “Settlement” is the engine’s name for this snapshot. |
| 09:09:30 | Subscribe to option chains in FULL mode. Fetch previous closes and arm eligible contracts here. The configured 09:13 reference time has no separate scheduler hook. |
| 09:14 | Enter FROZEN. The API rejects manual universe edits at the cutoff. There is no automatic rerank at the bell. |
| 09:15 | Enter TRADING. Start tracking per-contract last traded prices (LTPs) for the trigger. |
| 09:15:01–09:18:01 | Accept signals by batch receive time, including both endpoints. The one-second delay precedes a 180-second window. A late start gets only the remaining time. Starting at or after the deadline disarms entries. Monitoring continues. |
| 15:28 | Disarm and request end-of-day exits. The next scheduler check returns to IDLE and resets the feed without waiting for every sell to fill. |

## From 50 stocks to armed contracts

1. **Rank.** [Universe selection](../backend/engine/universe.py) drops rows with nonpositive LTP or previous close. Sort `100 × (LTP − previous close) / previous close` rounded to four decimals, descending, then normalized symbol ascending. Reverse that list for losers. These are the two ends of one ranking, with no sign filter.
2. **Subscribe.** Take five names from each end for trading and the next five from each end for subscription only. Deduplicate overlaps. Add NIFTY, BANKNIFTY and SENSEX independently of the stock ranking. Buffer names cannot fire in the current wiring.
3. **Build chains.** [Instrument selection](../backend/brokers/kite/instruments.py) uses settlement LTP or a REST spot lookup. Pick the nearest strike (lower on a tie), up to four strikes either side, both CE and PE. Use the nearest unexpired expiry. Stocks roll to the next available expiry with at most one weekday remaining. Indices keep the nearest expiry.
4. **Arm.** Only eligible contracts with a positive option `ohlc.close` receive an armed state. The [NSE pre-open FAQ](https://nsearchives.nseindia.com/web/mediaattachment/2025-12/FAQs_for_PreOpen_Session_in_Equity_Derivatives_FO_Segment_20251202123640.pdf) covers eligible futures. NSE options have no pre-open trade to use as a reference, so the engine carries the prior close into the signal and position record.

The example projects `50 + 3 + (20 + 3) × 9 × 2 = 467` subscriptions. Both preflight and subscription planning check the 2,400 soft cap. The [schema](../backend/config/schema.py) permits a cap up to 3,000.

## The exact entry test

**Previous close determines whether a contract can be armed. The immediately preceding valid price of that same contract determines whether it fires.**

The [feed](../backend/engine/feed.py) evaluates armed tokens while entries are enabled in TRADING. The [trigger](../backend/engine/trigger.py) ignores nonpositive prices. The first valid price seeds the baseline. Each subsequent valid price replaces it, including flat and down ticks. The pre-window second can seed the comparison.

| Prior close | Incoming LTP | Difference from preceding LTP | Result |
| --- | --- | --- | --- |
| ₹100 | ₹98.00 | — | Seed |
| ₹100 | ₹97.50 | −₹0.50 | Wait |
| ₹100 | ₹97.55 | +₹0.05 | Fire if inside the window and eligible |

The test is `current_ltp > previous_ltp`. Optional minimum and maximum premiums are inclusive, with zero disabling each bound. The legacy `min_diff` and `require_depth` fields do not gate the signal. Depth is used for pricing.

The first qualifying contract in feed order claims its underlying for the session **before** an order is placed. A skipped or failed order does not release that claim. The executor uses the signaling contract. [Strike selection](../backend/engine/strike_select.py) also implements automatic scoring and custom ATM offsets, but the running feed-to-executor path never calls `choose()`.

## Entry, fills and retries

[Execution workers](../backend/engine/executor.py) check the position book for ten concurrent positions and one per underlying across strikes and sides. Quantity is lots × contract lot size. A symbol override takes precedence over index lots and then the one-lot default. A nonzero per-trade cap checks signal LTP × quantity. The executor does not check `max_total_notional`.

The example uses NRML for stock options and MIS for index options. Both enter with immediate-or-cancel (IOC) LIMIT buys. Stock MARKET requests are converted to LIMIT. The [pricing functions](../backend/core/pricing.py) use each instrument’s tick size.

| Order | Example limit | Rounding |
| --- | --- | --- |
| Entry BUY | Positive best ask × 1.015, otherwise LTP × 1.015 | Up |
| Exit SELL | Positive best bid × 0.99, otherwise LTP × 0.99 | Down |
| EOD SELL | Same basis × 0.97 | Down |

A marketable limit may fill at a better price or leave quantity unfilled. Paper buys fill at the ask or LTP capped by the limit. Paper sells use the computed limit.

**Live entry ladder, three placement attempts total**

- After acknowledgement, check order history about every 50 ms for up to five seconds. COMPLETE activates the position. For a partial or unfilled IOC, subtract the reported fill, recompute the limit from the in-memory quote with signal values as fallback, wait 300 ms and place the residual as a new order.
- For limit price protection (LPP), [reprice](../backend/brokers/kite/orders.py) immediately using the lower available positive cap of `1.09 × live LTP` and `0.99 × parsed ceiling`. Round **down even for a buy**. The LPP allowance of three retries cannot extend the overall attempt limit.
- An immediate order-type rejection can fall back to LIMIT. Margin, RMS or authentication placement failures stop the attempt sequence. Network or rate-limit failures wait `min(0.5 × attempt, 2)` seconds before another attempt.

**Live edge case.** A timeout or an early WebSocket fill can leave the history check without a terminal result. The caller can retry as if nothing filled. Exhaustion can mark a partially filled entry FAILED. The strategy does not guarantee exactly-once execution.

## Exit decisions and operator controls

The [monitor](../backend/engine/exits.py) sleeps 25 ms between checks. For positive entry price and LTP, it computes long P&L as `100 × (basis − entry) / entry`, using LTP by default or a positive bid when configured. It updates the trailing levels before testing these rules in order. The first match wins.

| Priority | Rule | Example behavior |
| --- | --- | --- |
| 1 | Stop loss | Exit at P&L ≤ −5%. |
| 2 | Target | Exit at ≥ +30%. With trailing target enabled, the enabled target uses the +50% ceiling instead. |
| 3 | Trailing target | Off by default. Activate at ≥ +15%, then exit when LTP falls to or below 95% of peak LTP. |
| 4 | Trailing stop | Activate at ≥ +7%, then exit when LTP falls to or below 97% of peak LTP. |
| 5 | Time | Off by default. Exit when whole seconds held are strictly greater than 1,200. |
| 6 | End of day | At or after 15:28. The scheduler also requests square-off independently of this monitor toggle. |

Both trails ratchet upward only, rounded to four decimals. For example, a ₹100 entry and ₹110 peak set a ₹106.70 trailing stop. A pullback to ₹106.70 triggers it even though the gain has fallen below 7%.

[Manual controls](../backend/api/server.py) run separately from that priority list. Authenticated POST paths below are relative to `/api/v1`.

- `/positions/{pos_id}/exit` requests one sale. `/control/exit_all` requests all eligible sales and leaves entries enabled if already armed.
- `/control/kill_switch` with `{"confirm":"KILL"}` marks the system halted, disarms the feed and requests all eligible sales. It does not cancel pending orders or drain queued entries.
- The [position book](../backend/engine/positions.py) claims only ACTIVE positions, changing them to EXITING once. Live exits use DAY LIMIT sells with up to three placement attempts. LPP uses the same cap helper. Other placement failures wait 0.2 seconds × attempt. Acknowledgement links an order ID. A COMPLETE sell closes the position. A failed sell can leave status EXITING even after the flag clears, blocking a new claim.
- Every two seconds in live mode, a successful broker snapshot can mark a missing or zero-quantity position as MANUAL_BROKER if it has no exit order ID. Failed reads leave the book intact. Quantity drift is reported. Recognized external holdings can be adopted unmanaged. **A queued flatten request does not confirm a flat account.**

## Request budgets and verification

The [local limiter](../backend/brokers/kite/ratelimit.py) shares rolling limits of **10 orders per second, 400 per 60 seconds and 5,000 per 86,400 seconds** across live entries, exits and retries in one process. An order waits up to one second for capacity. Quote and other request buckets are 1/s and 10/s respectively. Some callers ignore acquisition failure and history polling bypasses these buckets.

[Daily clock](../tests/test_daily_cycle.py) · [Ranking](../tests/test_universe.py) · [Trigger](../tests/test_trigger.py) · [Pricing](../tests/test_pricing.py) · [Orders](../tests/test_orders.py) · [Exits](../tests/test_exits.py) · [Integration](../tests/test_integration.py) · [Overview](../README.md)

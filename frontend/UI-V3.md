# Console UI conventions

**Styling is inline, from CSS variables.** One token change in `index.css`
restyles the console, the operator's accent is a live variable rather than a
rebuilt class, and there is no cascade to trace while reading a screen.
`lib/style.ts` holds the shared vocabulary.

**Config edits are merge patches.** Each Save sends only the paths that changed
(`lib/patch.ts`), so two sections never overwrite each other and a 422 can be
shown verbatim, pointing at a real JSON path.

**Curated config, not a generated form.** `lib/sections.ts` groups the paths an
operator touches daily, in the order the engine makes the decisions, with the
sequence spelled out where behaviour is not obvious from a field name. Anything
uncurated stays reachable through Settings → Raw.

**Sections that need a restart say so.** `structural: true` renders a
RESTART REQUIRED badge; the patch is accepted either way.

**Credentials are documented, not edited.** `credentials.json` is never returned
by the API, so that tab shows the shape and runs five real requests as a
connection test.

**Dashboard P&L is sampled client-side.** `/status` is a point-in-time snapshot
with no history, so the curve is what this console has watched since it was
opened. The card says so rather than implying a server-side series.

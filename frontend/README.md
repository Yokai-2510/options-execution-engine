# Operator console

React 18, TypeScript and Vite. The console reads a running backend. The public sign-in page has no fixture data or guest credentials.

## Local development

Start the [backend](../README.md#quick-start), then run these commands from this directory.

```sh
npm ci
npm run dev
```

Open http://localhost:5173. The development defaults use the API on 127.0.0.1:8080. Use the advanced token option with your local `api.auth_token`, or sign in with a configured operator account.

Run `npm run typecheck` and `npm run build` before deploying. See [UI conventions](UI-V3.md) for styling and configuration edits.

## Cloudflare Pages

Use `frontend` as the project root, `npm run build` as the build command and `dist` as the output directory. Set both variables in the build environment. Replace the example hostname with your HTTPS backend.

```dotenv
VITE_API_BASE=https://api.example.com/api/v1
VITE_WS_URL=wss://api.example.com/api/v1/ws
```

Vite embeds these values in public JavaScript. Keep credentials and tokens out of them. Add the exact console origin (`https://options-execution-engine.pages.dev`) to the backend’s `api.cors_origins`. Rebuild after changing either URL. Check the sign-in health indicator and an authenticated WebSocket connection before sharing the link.

For a portfolio deployment, use an isolated paper instance and keep operator access private. The console can change engine settings.

## Other static hosts

The root [Wrangler configuration](../wrangler.jsonc) targets Workers static assets, a separate deployment from Pages. Build the frontend before deploying it. Netlify and Vercel also need the two build variables above. For hosting under a subdirectory, set `VITE_BASE` to that path, including both slashes.

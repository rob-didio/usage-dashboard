# Usage Dashboard

## Running the development build

After changing the app, run `make run` and verify the running dashboard is the latest local build before handing it back.

## Zero token use at runtime

The running dashboard must consume **zero additional AI tokens**. Apply this to every feature, including startup, automatic refresh, manual actions, background work, error recovery and any companion processes.

- Use read-only usage records, cached prices and deterministic local calculations. Never send prompts, invoke models or embeddings, start agent turns, or cause another service to do so for the dashboard.
- If a reading or price is unavailable, show that clearly. Never use an AI call to fill a gap.
- Verify new data paths with local tests or fixtures and check for direct and indirect model calls before shipping. Preserve the WebKit policy that blocks network requests.

This rule covers running the app. It does not prohibit using a coding assistant to develop it.

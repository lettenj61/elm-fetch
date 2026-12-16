# elm-fetch (working title)

Reusable effect code for using the browser's WHATWG Fetch API from an Elm application, with types. It is distributed not as a regular Elm package but as a set of modules you copy into your application's source tree, together with a small JavaScript runtime.

The core of the design: continuations are expressed as data (a tag), not as functions, and the Elm side holds no state for in-flight requests. Each request carries a correlation ID and an arbitrary tag; the JavaScript runtime copies the tag back onto the response untouched. Dispatching completions is ordinary case analysis in `update`, after decoding the tag back into an intent. Cancellation and timeouts go through `AbortController`.

## Layout

- `DESIGN.md` is the design document: the constraints it assumes, the wire protocol, the design decisions and their reasoning, and the limitations.
- `ROADMAP.md` is the draft feature roadmap. Candidates are scored on four axes (demand, maturity, thinness of state, transfer overhead), with a working plan per version.
- `elm/Ports.elm` is the port module, placed on the application side.
- `elm/Fetch.elm` holds the type definitions and the encoding and decoding of envelopes.
- `elm/Fetch/Builder.elm` is the optional convenience layer for building requests (per-method helpers and override functions). Copy it only if you want it.
- `js/fetch-runtime.js` is the JavaScript runtime.
- `js/perf-test.mjs` is the perf test for the base64 conversion. Run it with `node js/perf-test.mjs`; it checks correctness and reports the speed comparison against the pre-chunking baseline.
- Tests live in `tests/` (Elm unit tests, runtime tests, and contract fixtures) and `js/runtime.test.mjs`; see `tests/README.md` for how to run each layer.
- `examples/simple/` shows a single request and cancellation.
- `examples/dashboard/` shows waiting on several requests, dependency chains, retry, and cancelling everything at once.
- `examples/httpbin/` is an interactive demo that calls httpbin with only the current API. The scenarios it cannot express, and why, are listed on the page itself and feed the next design round.

## Status

Design version 0.2. The Elm code is verified to compile with Elm 0.19.1, and the JavaScript runtime is verified to run on Node.

## Getting started

In each example's directory, run `elm make src/Main.elm --output=elm.js` and load it from `index.html`. Each example references the repository's top-level `elm/` directory directly through `source-directories` in its `elm.json`, so `elm/` is the single source of truth for Fetch.elm and Ports.elm. Start the static file server at the repository root, not inside an example directory: each `index.html` loads the shared runtime as `../../js/fetch-runtime.js`, and with an example directory as the server root that request 404s and the browser blocks the module with an empty MIME type error. See section 9 of `DESIGN.md` for the wiring details.

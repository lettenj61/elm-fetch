# Tests

Three layers, following section 11 of DESIGN.md.

## Layer 1: Elm unit tests

`tests/elm/` is a small Elm application whose source-directories point at the shared `elm/` directory, the same layout the examples use. It tests `Fetch.encodeRequest` and `Fetch.decodeOutcome`, which Fetch.elm exposes for this purpose.

```
cd tests/elm
npm install
npx elm-test
```

Requires the Elm compiler on PATH, for example via mise from the repository root.

## Layer 2: JavaScript runtime tests

`js/runtime.test.mjs` runs on Node's built-in test runner with no extra dependencies. `fetch` is stubbed, and the cases cover the response envelope shape, failure classification, tag echo, duplicate ids, protocol version handling, and option validation.

```
node --test js/runtime.test.mjs
```

## Layer 3: contract fixtures

`tests/fixtures/` holds representative request envelopes as JSON. The runtime tests consume them directly. The Elm encoder tests assert the same cases by name (basic, post-json, bytes, legacy) with inline expected values, so a protocol change has to update both sides deliberately.

## Perf test

`js/perf-test.mjs` is kept separate from the test runs: it reports timings rather than asserting them. See the top-level README.

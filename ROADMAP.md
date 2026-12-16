# elm-fetch feature roadmap

Status: draft. The evaluation axes and the verdicts on candidates were laid down on 2026-12-16; the scope of each version is not final.
Basis: the design decisions of DESIGN.md version 0.2 carry over. Three of them also serve as the ground for evaluation: continuations are expressed as data (tags), the Elm side holds no implicit state, and HTTP error statuses are not treated as failures.

## 1. Evaluation axes

Each candidate feature is scored on four axes.

- Demand: how widely real HTTP client libraries support it. The yardsticks are whether ky and axios ship it as standard, and whether users touch it in everyday work.
- Maturity: the stability of the specification and browser implementations on the fetch side. The yardstick is whether it is defined in the WHATWG Fetch standard and widely usable in major browsers.
- Thinness of state: whether state management in Elm stays thin. The yardstick is whether the library brings no retained values or functions into the application's Model, and whether any added state stays inside the request data itself.
- Realistic transfer: whether the overhead of sending data through ports stays in a realistic range. The yardstick is whether the cost of JSON encoding and base64 conversion is acceptable for the size and frequency of bodies involved.

## 2. Decision rules

- Only candidates that pass all four axes enter the core.
- A candidate that fails thinness of state or realistic transfer goes to a helper module or to documented usage patterns, not the core.
- A candidate that fails maturity is deferred, however high its demand.
- A candidate with thin demand may be dropped even if it passes the other axes.

## 3. Measured transfer overhead

Measured on 2026-12-16 in Node, as a round trip of JSON encoding and decoding of the envelope. The cost for text bodies is as follows, and is negligible in the range of ordinary API responses.

| Body size | Envelope characters | Encode and decode round trip |
| --- | --- | --- |
| 1KB | 1052 | 0.01 ms |
| 100KB | 102428 | 0.44 ms |
| 1MB | 1048604 | 4.14 ms |

Binary is a different story. Base64 inflates the size by about 33%, and the runtime's conversion at the time was per-byte string concatenation, costing about 15 ms for 64 KB, about 63 ms for 256 KB, and about 121 ms for 1 MB one way. That is an implementation inefficiency, not a limit of the representation, and chunked conversion brings it down by an order of magnitude. It is handled as a patch-level fix, separate from version planning.

## 4. Candidate evaluations

| Candidate | Demand | Maturity | Thin state | Realistic transfer | Verdict |
| --- | --- | --- | --- | --- | --- |
| Add credentials, cache, redirect | High | High | No addition | No addition | Core, v0.3 |
| Add mode, referrerPolicy, keepalive | Medium to low | High | No addition | No addition | Core, v0.4 |
| Add integrity, priority | Low | High | No addition | No addition | Dropped |
| Complete response metadata: final URL and redirected | Medium | High | No addition | No addition | Core, v0.3 |
| Builder and ergonomics layer | High | N/A, pure Elm | Depends on the shape | No addition | Core, v0.3 |
| urlencoded body | High | High | No addition | Good | Core, v0.3 |
| FormData body | High | High | Depends on part representation | Byte parts share the base64 conditions | v0.4 |
| Retry | High | N/A, a policy question | Depends on where it lives | Body is resent on each attempt | Helper layer, v0.4 |
| Hooks and interceptors | High | N/A | Fails if it holds functions | No addition | Document as patterns |
| Streaming responses | Medium, growing | High | Fails | Conditional | Design spike, v0.5 candidate |
| Download progress | Medium | Depends on streaming | Fails | Conditional | Decided together with streaming |
| Upload progress | Medium | No mechanism in fetch | N/A | N/A | Permanently out of scope |

### 4.1 The remaining RequestInit fields

credentials, cache, and redirect need only new fields on Request and pass-through in the runtime, and add no state. credentials is essential for APIs that use cookie authentication, and the fixed same-origin behavior already surfaced as a limitation in the httpbin demo. mode, referrerPolicy, and keepalive can be added in the same shape, but demand is a step lower, so they move to a later version. integrity serves subresource integrity, which is thin for direct fetch requests, and priority is only an optimization hint, so both are dropped on the demand axis.

### 4.2 Completing response metadata

The current Response returns only status, statusText, headers, and body, and discards the final URL and the redirected flag that fetch's Response carries. Authentication flows and redirect verification need them, and the cost is near zero. They go into v0.3 together with the rest.

### 4.3 The builder and ergonomics layer

What ky and axios users touch every day is not low-level request specification. It is short per-method calls, baseURL joining, searchParams assembly, shared headers and authentication, and receiving responses with JSON decoding included. Assembling the full Request record on every call proved verbose in the httpbin demo as well. All of this can be expressed as pure Elm functions and a configuration record passed as a value, with no state. A stateful client instance, by contrast, is not adopted: configuration is passed as a value on each call.

### 4.4 Form submissions

urlencoded needs only a new Body variant holding a list of key-value pairs. FormData is equally simple for text parts, but file parts are the problem: Elm File values cannot be encoded as JSON, so they cannot cross a port as they are. Parts need a representation as text and base64 byte strings, and connecting file selection stays an application responsibility, separated from the library. That decision sits in v0.4.

### 4.5 Retry and hooks

Retry is a headline feature of ky and demand is high. Implemented inside the runtime, however, the attempt count and the retry timer become state hidden on the JavaScript side, which hurts both auditability and thinness of state. On the Elm side, a Request is data, so a retry can stay thin: the attempt count rides on the tag, and a failed Outcome is re-issued. Its home is not the core but a helper module built on the tag scheme. Hooks and interceptors reduce, in Elm, to applying pure functions while assembling a request and while handling an Outcome. They are documented as usage patterns rather than added as API.

### 4.6 Streaming and progress

ReadableStream itself is widely available in major browsers and passes maturity. The other two axes fail. An accumulation buffer lives permanently in the application's Model, thickening state, and every chunk round-trips through a port and an update, so backpressure does not work. Low-rate uses such as language model token generation could tolerate this, but the center of demand is still ordinary requests and responses. This waits for a concrete use case and is a design spike candidate for v0.5. Download progress is an application of streaming and is decided together with it. Upload progress has no mechanism in fetch and stays out of scope.

## 5. Working plan per version

- Patch level: switch the runtime's base64 conversion to chunked conversion and cut the cost for large binary bodies. Neither the protocol nor the API changes.
- v0.3: credentials, cache, and redirect. Response metadata completion. urlencoded body. The first round of the builder and ergonomics layer: per-method helpers, baseURL joining, searchParams assembly, authentication helpers, and response receiving with a decoder.
- v0.4: mode, referrerPolicy, and keepalive. FormData bodies, including settling the part representation. The retry helper module.
- v0.5 candidate: a design spike for streaming responses. Whether to scope it to text chunks or include line-based delivery is decided by the spike's outcome.

## 7. The v0.3 scope and implementation steps

Status: the recommended line, drawn on 2026-12-16. Steps are sized so that one step is handled by one pull request.

### 7.1 What goes into v0.3

| Step | Content | Kind | Depends on |
| --- | --- | --- | --- |
| 0 | Chunked base64 conversion in the runtime | Patch; protocol and API unchanged | Nothing |
| 1 | credentials, cache, redirect, and a version number in the protocol | Protocol and API change | Nothing |
| 2 | Response metadata completion: final URL and redirected | Protocol and API change | Nothing |
| 3 | urlencoded body | Protocol and API change | Nothing |
| 4 | The builder core: a default Request, per-method helpers, field override functions | Pure Elm | Best after steps 1 to 3 settle the shape |
| 5 | URL helpers: baseURL joining and searchParams assembly | Pure Elm | 4 |
| 6 | Authentication helpers and status code predicates | Pure Elm | 4 |
| 7 | Response receiving with a decoder | Pure Elm | 4; includes a classification design decision |

Note on step 1: the version number enters the envelope for the first time. Missing fields are interpreted by the runtime as defaults, so an older Fetch.elm with a newer runtime, and a newer Fetch.elm with an older runtime, both keep working. Because the library is copied into user source trees, versions mix in the wild, and this compatibility is the premise of every protocol change after v0.3.

Note and recommendation on step 7: decoding failures are not mixed into Fetch's Error. The current judgment, that ExpectJson leaves decoding as an application responsibility, is kept, and the helper returns decoding results with Decode's Error as it is. Applications can handle transport failures and decoding failures separately.

### 7.2 What does not go into v0.3

| Candidate | Target | Reason |
| --- | --- | --- |
| mode, referrerPolicy, keepalive | v0.4 | Same shape as step 1, but demand is a step lower; deferred to keep v0.3 tight |
| FormData body | v0.4 | The file part representation needs a design decision |
| Retry helper module | v0.4 | The tag-based re-issue pattern is layered on once the v0.3 builder layer is stable |
| Documenting hooks and interceptors patterns | v0.4 | Documentation, not new API; written once the builder layer's shape is settled |
| A base64 to Bytes conversion helper | v0.4 candidate | The representation itself cannot change, but a decoding helper on the Elm side has demand |
| Streaming responses and download progress | Design spike in v0.5 | The thickness of state and the backpressure problem are verified first |
| Upload progress | No plan; permanently out of scope | fetch has no way to obtain it |
| integrity, priority | No plan | Demand is thin; its appearance is the condition for reconsidering |
| Streaming request bodies | No plan | Implementations are limited to the Chromium family; fails the maturity axis |

## 7.3 Test strategy

Decided on 2026-12-16. The three layers of DESIGN.md section 11 are implemented in the following shape.

- Layer 1 is Elm unit tests with elm-test. A dedicated Elm application lives in tests/elm/ and points at elm/ through source-directories. The targets are the shape of encodeRequest's output and the decoding of incoming envelopes by decodeOutcome.
- Layer 2 is JavaScript runtime unit tests on Node's built-in node --test, adding no dependencies. With fetch stubbed, they cover the response envelope shape, failure classification, tag echo, duplicate ids, and validation of the version number and option values.
- Layer 3, the contract, is fixed by golden fixtures: representative envelope JSON in tests/fixtures/. The Elm tests check that encoding matches the fixtures; the JavaScript tests check the response envelope shape against the same fixtures. A protocol change comes with fixture updates.
- The perf test stays separate and is not mixed into the regular test runs.
- GitHub Actions runs elm-test, node --test, and compilation of the examples.
- The infrastructure lands in its own PR after step 1 merges; from step 2 on, features and their tests go into the same PR.

## 8. Open questions

- Where the builder layer lives: decided 2026-12-17, a separate module `Fetch.Builder` (step 4).
- For response receiving with a decoder, which Error classification a decoding failure falls into. It has to stay consistent with the current judgment that ExpectJson leaves decoding as an application responsibility.
- How FormData byte parts carry a file identifier and a content type.
- In the retry helper module, what mechanism expresses the wait between attempts.
- Whether to introduce protocol versioning at the point fields are added. Left open in DESIGN.md section 10; the v0.3 protocol change is its first concrete case.

# httpbin demo

An interactive demo that exercises the current elm-fetch API (v0.2) against [httpbin](https://httpbin.org). It is built only from the existing `Fetch` module: no library additions were made for this demo, so everything that works here works with the library as it stands today.

Build it from this directory:

```sh
elm make src/Main.elm --output=elm.js
```

then start the static file server at the **repository root**, not in this directory, and open the example path under it:

```sh
# from the repository root
python3 -m http.server 12345
# open http://localhost:12345/examples/httpbin/
```

This matters because `index.html` imports the shared runtime as `../../js/fetch-runtime.js`. If the server root is this example directory, that import resolves to `/js/fetch-runtime.js` above the server root, the request 404s, and the browser blocks the module with an empty MIME type error. The same applies to the other examples.

The page needs network access to `https://httpbin.org`; the base URL field at the top can be pointed at another httpbin-compatible host.

## What it covers

- GET with query parameters and a custom header (`/get`)
- POST and PUT with JSON bodies, POST with a text body, POST with a urlencoded form body, DELETE (`/post`, `/put`, `/delete`)
- HTTP error statuses as ordinary responses (`/status/404`, `/status/500`)
- Timeout against a slow endpoint (`/delay/3` with a 1000 ms timeout)
- Manual cancellation of an in-flight request (`/delay/5`, plus cancel-all)
- Redirects as fetch follows them (`/redirect/2`)
- Binary responses as base64 strings (`/bytes/64`, `/image/png`)
- Authorization headers assembled by hand (`/bearer`, `/basic-auth/user/pass`)
- Transparent gzip handling by the browser (`/gzip`)

Each run reports its status line or error kind, response headers and body, and elapsed time, and appends a one-line summary to the history list.

## What it deliberately does not fake

The bottom of the page lists scenarios the current API cannot express, each with the missing piece: mode / referrer policy fields, multipart form bodies with file parts, streaming responses, and real `Bytes` values on the Elm side. That list is the input for the next design round. Cross-origin cookies left the list in v0.3 step 1: `credentials` is now a Request field, although httpbin.org's CORS headers still do not allow a credentialed cross-origin demonstration from a browser.

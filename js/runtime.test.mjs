// Tests for fetch-runtime.js, run with: node --test js/runtime.test.mjs
//
// fetch is stubbed per test. Request envelopes come from the shared
// fixtures in tests/fixtures where a case has one, so the Elm encoder
// tests and these tests describe the same contract cases by name.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { attachFetch } from "./fetch-runtime.js";

const fixturesDir = join(dirname(fileURLToPath(import.meta.url)), "..", "tests", "fixtures");
const fixture = (name) => JSON.parse(readFileSync(join(fixturesDir, name), "utf8"));

function harness(fetchImpl) {
  globalThis.fetch = fetchImpl;
  let handler;
  const sent = [];
  attachFetch({
    ports: {
      fetchOut: { subscribe(fn) { handler = fn; } },
      fetchIn: { send(v) { sent.push(v); } },
    },
  });
  return { send: (msg) => handler(msg), sent };
}

function okResponse({ status = 200, statusText = "OK", text = "{}", bytes = new Uint8Array() } = {}) {
  return {
    status,
    statusText,
    url: "https://example.test/api/user",
    redirected: false,
    headers: new Headers({ "Content-Type": "application/json" }),
    text: async () => text,
    arrayBuffer: async () => bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength),
  };
}

test("basic: response envelope shape and tag echo", async () => {
  const { send, sent } = harness(async () => okResponse({ text: "{\"name\":\"Elm\"}" }));
  await send(fixture("request-basic.json"));
  assert.equal(sent.length, 1);
  assert.equal(sent[0].outcome, "response");
  assert.equal(sent[0].id, 1);
  assert.equal(sent[0].tag, "basic");
  assert.equal(sent[0].status, 200);
  assert.equal(sent[0].body, "{\"name\":\"Elm\"}");
  assert.equal(sent[0].url, "https://example.test/api/user");
  assert.equal(sent[0].redirected, false);
  assert.deepEqual(sent[0].headers, [["content-type", "application/json"]]);
});

test("post-json: body is serialized and Content-Type is filled in", async () => {
  let seen;
  const { send, sent } = harness(async (url, init) => { seen = init; return okResponse(); });
  await send(fixture("request-post-json.json"));
  assert.equal(sent[0].outcome, "response");
  assert.deepEqual(JSON.parse(seen.body), { name: "elm", count: 1 });
  assert.ok(seen.headers.some(([k, v]) => k.toLowerCase() === "content-type" && v === "application/json"));
  assert.equal(seen.credentials, "include");
  assert.equal(seen.cache, "no-store");
  assert.equal(seen.redirect, "manual");
});

test("bytes: base64 request body is decoded and the response body is encoded", async () => {
  let seen;
  const responseBytes = new Uint8Array([9, 8, 7, 0, 255]);
  const { send, sent } = harness(async (url, init) => { seen = init; return okResponse({ bytes: responseBytes }); });
  await send(fixture("request-bytes.json"));
  assert.deepEqual(Array.from(seen.body), [0, 1, 2, 250, 251, 255]);
  assert.equal(seen.credentials, "omit");
  assert.equal(sent[0].body, Buffer.from(responseBytes).toString("base64"));
});

test("metadata: a redirected response reports the final url and the redirected flag", async () => {
  const { send, sent } = harness(async () => ({ ...okResponse(), url: "https://example.test/final", redirected: true }));
  await send(fixture("request-basic.json"));
  assert.equal(sent[0].url, "https://example.test/final");
  assert.equal(sent[0].redirected, true);
});

test("form: fields become a URLSearchParams body", async () => {
  let seen;
  const { send, sent } = harness(async (url, init) => { seen = init; return okResponse(); });
  await send(fixture("request-form.json"));
  assert.equal(sent[0].outcome, "response");
  assert.ok(seen.body instanceof URLSearchParams);
  assert.equal(seen.body.toString(), "name=elm&kind=demo+app");
});

test("legacy: an envelope without v or the new fields still runs with browser defaults", async () => {
  let seen;
  const { send, sent } = harness(async (url, init) => { seen = init; return okResponse(); });
  await send(fixture("request-legacy.json"));
  assert.equal(sent[0].outcome, "response");
  assert.equal("credentials" in seen, false);
  assert.equal("cache" in seen, false);
  assert.equal("redirect" in seen, false);
});

test("invalid: unknown protocol version is rejected", async () => {
  const { send, sent } = harness(async () => okResponse());
  await send({ ...fixture("request-basic.json"), id: 10, v: 99 });
  assert.equal(sent[0].outcome, "failure");
  assert.equal(sent[0].errorKind, "invalid");
  assert.match(sent[0].message, /version/);
});

test("invalid: out-of-set option value is rejected", async () => {
  const { send, sent } = harness(async () => okResponse());
  await send({ ...fixture("request-basic.json"), id: 11, credentials: "sometimes" });
  assert.equal(sent[0].errorKind, "invalid");
});

test("invalid: duplicate request id is rejected", async () => {
  const slow = (url, init) => new Promise((resolve, reject) => {
    init.signal.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
  });
  const { send, sent } = harness(slow);
  const envelope = { ...fixture("request-basic.json"), id: 12, timeoutMs: null };
  const first = send(envelope);
  await send(envelope);
  assert.equal(sent[0].errorKind, "invalid");
  assert.match(sent[0].message, /Duplicate/);
  await send({ kind: "cancel", id: 12 });
  await first;
});

test("invalid: GET with a body is rejected", async () => {
  const { send, sent } = harness(async () => okResponse());
  await send({ ...fixture("request-basic.json"), id: 13, body: { kind: "text", text: "nope" } });
  assert.equal(sent[0].errorKind, "invalid");
});

test("timeout: a request exceeding timeoutMs fails as timeout", async () => {
  const slow = (url, init) => new Promise((resolve, reject) => {
    init.signal.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
  });
  const { send, sent } = harness(slow);
  await send({ ...fixture("request-basic.json"), id: 14, timeoutMs: 20 });
  assert.equal(sent[0].errorKind, "timeout");
});

test("abort: cancel fails the request as abort", async () => {
  const slow = (url, init) => new Promise((resolve, reject) => {
    init.signal.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
  });
  const { send, sent } = harness(slow);
  const pending = send({ ...fixture("request-basic.json"), id: 15, timeoutMs: null });
  await send({ kind: "cancel", id: 15 });
  await pending;
  assert.equal(sent[0].errorKind, "abort");
});

test("network: a fetch rejection that is not an abort fails as network", async () => {
  const { send, sent } = harness(async () => { throw new TypeError("fetch failed"); });
  await send({ ...fixture("request-basic.json"), id: 16 });
  assert.equal(sent[0].errorKind, "network");
});

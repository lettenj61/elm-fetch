export function attachFetch(app) {
  const controllers = new Map();

  const send = (value) => app.ports.fetchIn.send(value);

  app.ports.fetchOut.subscribe(async (msg) => {
    if (msg.kind === "cancel") {
      const controller = controllers.get(msg.id);
      if (controller) {
        controller.abort();
      }
      return;
    }
    if (msg.kind !== "request") {
      return;
    }
    if (controllers.has(msg.id)) {
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "failure",
        errorKind: "invalid",
        message: "Duplicate request id: " + msg.id,
      });
      return;
    }

    let init;
    try {
      if (msg.v !== undefined && msg.v !== 1) {
        throw new Error("Unsupported protocol version: " + msg.v);
      }
      const headers = msg.headers.slice();
      init = {
        method: msg.method,
        headers,
      };
      applyOption(init, "credentials", msg.credentials, ["omit", "same-origin", "include"]);
      applyOption(init, "cache", msg.cache, ["default", "no-store", "reload", "no-cache", "force-cache", "only-if-cached"]);
      applyOption(init, "redirect", msg.redirect, ["follow", "error", "manual"]);
      if (msg.body.kind === "text") {
        init.body = msg.body.text;
      } else if (msg.body.kind === "json") {
        init.body = JSON.stringify(msg.body.json);
        const hasContentType = headers.some(
          (pair) => String(pair[0]).toLowerCase() === "content-type",
        );
        if (!hasContentType) {
          headers.push(["Content-Type", "application/json"]);
        }
      } else if (msg.body.kind === "bytes") {
        init.body = base64ToBytes(msg.body.base64);
      } else if (msg.body.kind === "form") {
        init.body = new URLSearchParams(msg.body.fields);
      }
      if (
        init.body !== undefined &&
        (msg.method === "GET" || msg.method === "HEAD")
      ) {
        throw new Error("Request with GET/HEAD method cannot have a body.");
      }
    } catch (err) {
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "failure",
        errorKind: "invalid",
        message: String(err && err.message ? err.message : err),
      });
      return;
    }

    const controller = new AbortController();
    controllers.set(msg.id, controller);
    init.signal = controller.signal;
    let timedOut = false;
    let timer = null;
    if (typeof msg.timeoutMs === "number") {
      timer = setTimeout(() => {
        timedOut = true;
        controller.abort();
      }, msg.timeoutMs);
    }

    try {
      const res = await fetch(msg.url, init);
      let body;
      if (msg.responseType === "bytes") {
        body = bytesToBase64(new Uint8Array(await res.arrayBuffer()));
      } else {
        body = await res.text();
      }
      send({
        id: msg.id,
        tag: msg.tag,
        outcome: "response",
        status: res.status,
        statusText: res.statusText,
        headers: Array.from(res.headers.entries()),
        body,
        url: res.url,
        redirected: res.redirected,
      });
    } catch (err) {
      const failure = timedOut
        ? { errorKind: "timeout", message: "The request timed out." }
        : err && err.name === "AbortError"
          ? { errorKind: "abort", message: "The request was aborted." }
          : {
              errorKind: "network",
              message: String(err && err.message ? err.message : err),
            };
      send({ id: msg.id, tag: msg.tag, outcome: "failure", ...failure });
    } finally {
      if (timer !== null) {
        clearTimeout(timer);
      }
      if (controllers.get(msg.id) === controller) {
        controllers.delete(msg.id);
      }
    }
  });
}

function applyOption(init, field, value, allowed) {
  if (value === undefined || value === null) {
    return;
  }
  if (!allowed.includes(value)) {
    throw new Error("Invalid " + field + " value: " + value);
  }
  init[field] = value;
}

function base64ToBytes(b64) {
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

function bytesToBase64(bytes) {
  let bin = "";
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    bin += String.fromCharCode.apply(null, bytes.subarray(i, i + chunkSize));
  }
  return btoa(bin);
}

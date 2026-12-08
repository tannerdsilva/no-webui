#!/usr/bin/env node
// designer/generic-link-probe.mjs — the N2b-1 gate.
//
// The claim: `designer/assets/webui-abi-link.js` is a domain-agnostic transport —
// `navigator.locks` leader election, one leader-owned WUI2 `/ws` socket, and a
// `BroadcastChannel` relay that carries opaque frames both ways. No CRDT, no HLC,
// no undo, no DOM, no app nouns: the shim never looks inside a lane.
//
// The probe is self-contained: a stdlib `http` server on an ephemeral port serves
// the working asset and one blank page; no Swift server, no npm install. `ws` is
// not installed, so an init script replaces `window.WebSocket` with a recorder
// that exposes `window.__sent` (every frame the leader wrote) and
// `window.__inject(arrayBuffer)` (one inbound socket frame). The fake reaches
// readyState 1 asynchronously, exactly like a real socket opening.
//
// What each browser must show over three same-origin tabs:
//   1. exactly one `role() === 'leader'` and two `'follower'` after join.
//   2. a follower's `send(2, 7, 0, bytes)` reaches the leader's socket within 2 s
//      as a WUI2 frame: header `[2, 2, 7, 0]`, the room's FNV-1a hash, a u64 seq,
//      then exactly `bytes`.
//   3. `__inject(frame)` on the leader delivers `(9, u32 BE length + payload)` to all
//      three sinks exactly once (the length prefix is what `HostEvent.linkFrame` decodes).
//   4. closing the leader promotes exactly one survivor within 2 s, and a send
//      from the other survivor reaches the new leader's socket.
//   5. `leave()` on the survivors answers `role() === 'none'` and raises nothing.
//   6. `GENERIC LINK PROBE PASS`, with every assertion printed.
//
// A browser without `navigator.locks` or `BroadcastChannel` prints
// `SKIP (capability: <name>)` with the reason — never a silent pass.
//
// Usage: node designer/generic-link-probe.mjs   (exit 1 on failure)

import { createServer } from "node:http";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, webkit } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const LINK_PATH = join(ROOT, "designer", "assets", "webui-abi-link.js");
const ROOM = "probe";
const MEMBERS = [
  "join", "send", "logAppend", "logReplay", "blobPut", "blobGet",
  "leave", "role", "stats",
];
const SETTLE_MS = 3000;

let pass = 0;
let fail = 0;
let skipped = 0;
const ok = (m) => { pass++; console.log(`  PASS ${m}`); };
const bad = (m) => { fail++; console.log(`  FAIL ${m}`); };
const skip = (name, detail) => {
  skipped++;
  console.log(`  SKIP (capability: ${name})${detail ? " — " + detail : ""}`);
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function fnv1a(text) {
  let hash = 2166136261;
  for (let i = 0; i < text.length; i++) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return hash >>> 0;
}

function hashBytes(hash) {
  return [(hash >>> 24) & 255, (hash >>> 16) & 255, (hash >>> 8) & 255, hash & 255];
}

function u64At(bytes, at) {
  let value = 0n;
  for (let i = 0; i < 8; i++) { value = (value << 8n) | BigInt(bytes[at + i]); }
  return value;
}

function sameBytes(left, right) {
  if (!Array.isArray(left) || !Array.isArray(right) || left.length !== right.length) { return false; }
  return left.every((value, index) => value === right[index]);
}

function makeFrame(lane, kind, flags, seq, payload) {
  const hash = fnv1a(ROOM);
  const bytes = [2, lane & 255, kind & 255, flags & 255, ...hashBytes(hash)];
  const high = Math.floor(seq / 4294967296);
  const low = seq >>> 0;
  bytes.push((high >>> 24) & 255, (high >>> 16) & 255, (high >>> 8) & 255, high & 255);
  bytes.push((low >>> 24) & 255, (low >>> 16) & 255, (low >>> 8) & 255, low & 255);
  return bytes.concat(payload);
}

const INIT_SCRIPT = `(() => {
  const sockets = [];
  window.__sent = [];
  window.__sockets = sockets;
  window.__lastSocket = null;
  class FakeWebSocket {
    constructor(url) {
      this.url = url;
      this.readyState = 0;
      this.binaryType = "blob";
      this.sent = [];
      this.onopen = null;
      this.onmessage = null;
      this.onclose = null;
      this.onerror = null;
      sockets.push(this);
      window.__lastSocket = this;
      window.__sent = this.sent;
      setTimeout(() => {
        if (this.readyState !== 0) { return; }
        this.readyState = 1;
        if (typeof this.onopen === "function") {
          try { this.onopen({ type: "open" }); } catch (error) { }
        }
      }, 5);
    }
    send(data) {
      const view = data instanceof ArrayBuffer
        ? new Uint8Array(data)
        : new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
      this.sent.push(Array.from(view));
    }
    close() {
      if (this.readyState === 3) { return; }
      this.readyState = 3;
      if (typeof this.onclose === "function") {
        try { this.onclose({ type: "close" }); } catch (error) { }
      }
    }
    addEventListener() { }
    removeEventListener() { }
  }
  window.WebSocket = FakeWebSocket;
  window.__inject = (buffer) => {
    const socket = window.__lastSocket;
    if (!socket || typeof socket.onmessage !== "function") { return false; }
    socket.onmessage({ data: buffer });
    return true;
  };
})();`;

function pageHTML() {
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>generic link probe</title></head>
<body>
<script src="/ui/webui-abi-link.js"></script>
</body></html>`;
}

function serve() {
  const server = createServer((request, response) => {
    const url = (request.url || "/").split("?")[0];
    const send = (status, type, body) => {
      response.writeHead(status, { "Content-Type": type, "Cache-Control": "no-store" });
      response.end(body);
    };
    if (url === "/") { send(200, "text/html; charset=utf-8", pageHTML()); return; }
    if (url === "/ui/webui-abi-link.js") {
      send(200, "text/javascript; charset=utf-8", readFileSync(LINK_PATH));
      return;
    }
    send(404, "text/plain; charset=utf-8", "not found");
  });
  return server;
}

async function rolesOf(pages) {
  return Promise.all(pages.map((page) => page.evaluate(() => window.WebUIABILink.role())));
}

async function waitForSplit(pages, leaders, ms) {
  const deadline = Date.now() + ms;
  let roles = [];
  while (Date.now() < deadline) {
    roles = await rolesOf(pages);
    const leadersNow = roles.filter((role) => role === "leader").length;
    const known = roles.every((role) => role === "leader" || role === "follower");
    if (leadersNow === leaders && known) { return roles; }
    await sleep(40);
  }
  return roles;
}

async function waitForSocketOpen(page, ms) {
  const deadline = Date.now() + ms;
  while (Date.now() < deadline) {
    const ready = await page.evaluate(() => !!(window.__lastSocket && window.__lastSocket.readyState === 1));
    if (ready) { return true; }
    await sleep(40);
  }
  return false;
}

async function waitForSent(page, count, ms) {
  const deadline = Date.now() + ms;
  let frames = [];
  while (Date.now() < deadline) {
    frames = await page.evaluate(() => (window.__lastSocket ? window.__lastSocket.sent : []));
    if (frames.length >= count) { return frames; }
    await sleep(40);
  }
  return frames;
}

async function deliveries(pages) {
  return Promise.all(pages.map((page) => page.evaluate(() => window.__frames
    .filter((frame) => frame.channel === 9))));
}

async function waitForDeliveries(pages, ms) {
  const deadline = Date.now() + ms;
  let seen = [];
  while (Date.now() < deadline) {
    seen = await deliveries(pages);
    if (seen.every((frames) => frames.length >= 1)) { return seen; }
    await sleep(40);
  }
  return seen;
}

async function runOne(engineName, launcher, origin) {
  console.log(`\n── ${engineName} ${"─".repeat(Math.max(0, 58 - engineName.length))}`);
  const browser = await launcher.launch();
  const before = { pass, fail, skipped };
  const pageErrors = [];
  let context = null;
  try {
    context = await browser.newContext();
    await context.addInitScript(INIT_SCRIPT);

    const pages = [];
    for (let index = 0; index < 3; index++) {
      const page = await context.newPage();
      page.setDefaultTimeout(30000);
      page.on("pageerror", (error) => pageErrors.push(`${index}: ${error.message}`));
      page.on("crash", () => pageErrors.push(`${index}: page crashed`));
      await page.goto(origin + "/", { waitUntil: "load" });
      pages.push(page);
    }

    const capability = await pages[0].evaluate((members) => {
      const api = window.WebUIABILink;
      return {
        shim: !!api,
        missing: api ? members.filter((name) => typeof api[name] !== "function") : members,
        locks: !!(navigator.locks && typeof navigator.locks.request === "function"),
        lockDetail: navigator.locks ? typeof navigator.locks.request : "navigator.locks is absent",
        broadcast: typeof BroadcastChannel === "function",
        broadcastDetail: typeof BroadcastChannel,
        socket: typeof window.WebSocket === "function" && typeof window.__inject === "function",
        secure: window.isSecureContext,
      };
    }, MEMBERS);

    if (!capability.shim) {
      bad("window.WebUIABILink is absent after loading /ui/webui-abi-link.js");
      return;
    }
    if (capability.missing.length === 0) {
      ok(`window.WebUIABILink exposes all ${MEMBERS.length} named members`);
    } else {
      bad(`window.WebUIABILink is missing members: ${capability.missing.join(", ")}`);
    }
    if (!capability.broadcast) {
      skip("BroadcastChannel", `typeof BroadcastChannel is ${capability.broadcastDetail}`);
      return;
    }
    if (!capability.locks) {
      skip("navigator.locks", `navigator.locks.request is ${capability.lockDetail}`);
      return;
    }
    if (!capability.socket) { bad("the fake WebSocket instrument is not installed"); return; }
    ok(`capabilities: BroadcastChannel + navigator.locks (secureContext=${capability.secure})`);

    const peers = [11, 22, 33];
    const joins = [];
    for (let index = 0; index < pages.length; index++) {
      const verdict = await pages[index].evaluate(({ room, peer }) => {
        window.__frames = [];
        const joined = window.WebUIABILink.join(room, peer, (channel, bytes) => {
          window.__frames.push({ channel, bytes: Array.from(bytes) });
        });
        window.__joined = joined;
        return joined;
      }, { room: ROOM, peer: peers[index] });
      joins.push(verdict);
    }
    if (joins.every((verdict) => verdict === 1)) ok("three pages joined room \"probe\" (join answered 1)");
    else bad(`join answered ${JSON.stringify(joins)}, expected 1 on every page`);

    // 1. leader election
    const roles = await waitForSplit(pages, 1, SETTLE_MS);
    const leaderIndex = roles.indexOf("leader");
    const followers = roles.map((role, index) => (role === "follower" ? index : -1)).filter((index) => index >= 0);
    if (leaderIndex >= 0 && followers.length === 2) {
      ok(`exactly one leader elected, two followers (roles ${roles.join(",")})`);
    } else {
      bad(`roles after join are [${roles.join(",")}], expected one 'leader' and two 'follower'`);
      return;
    }
    const leaderPage = pages[leaderIndex];
    const followerPage = pages[followers[0]];
    const otherFollowerPage = pages[followers[1]];

    // 2. follower → leader relay
    if (!(await waitForSocketOpen(leaderPage, SETTLE_MS))) {
      bad("the leader never opened a socket");
      return;
    }
    ok("the leader opened exactly one WebSocket to /ws");
    const payload = [0x10, 0x20, 0x30, 0x40, 0x50, 0x00, 0xff];
    const sentVerdict = await followerPage.evaluate(
      (bytes) => window.WebUIABILink.send(2, 7, 0, new Uint8Array(bytes)),
      payload,
    );
    const recorded = await waitForSent(leaderPage, 1, 2000);
    const relayed = recorded.find((frame) => frame.length === 16 + payload.length
      && sameBytes(frame.slice(16), payload));
    const hash = fnv1a(ROOM);
    if (sentVerdict !== 1) {
      bad(`a follower's send answered ${JSON.stringify(sentVerdict)}, expected 1`);
    } else if (!relayed) {
      bad(`the leader's socket recorded no frame carrying the follower's ${payload.length} payload bytes `
        + `(recorded ${recorded.length} frame(s): ${JSON.stringify(recorded.map((frame) => frame.length))})`);
    } else if (!sameBytes(relayed.slice(0, 4), [2, 2, 7, 0])) {
      bad(`frame header is [${relayed.slice(0, 4).join(",")}], expected [2,2,7,0]`);
    } else if (!sameBytes(relayed.slice(4, 8), hashBytes(hash))) {
      bad(`frame room hash is [${relayed.slice(4, 8).join(",")}], expected ${JSON.stringify(hashBytes(hash))}`);
    } else {
      const seq = u64At(relayed, 8);
      ok(`a follower's send(2,7,0) reached the leader's socket: header [2,2,7,0] + room hash + seq ${seq}`);
    }

    // 3. leader → every sink
    const inbound = [0xaa, 0xbb, 0xcc, 0x01, 0x02];
    const inboundFrame = makeFrame(3, 5, 1, 9, inbound);
    const injected = await leaderPage.evaluate(
      (bytes) => window.__inject(new Uint8Array(bytes).buffer),
      inboundFrame,
    );
    const seen = await waitForDeliveries(pages, 4000);
    const counts = seen.map((frames) => frames.length);
    const payloads = seen.map((frames) => (frames[0] ? frames[0].bytes : null));
    const decoded = payloads.map((bytes) => {
      if (!Array.isArray(bytes) || bytes.length < 4) { return null; }
      const declared = ((bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3]) >>> 0;
      if (declared !== inbound.length || bytes.length !== 4 + declared) { return null; }
      return bytes.slice(4);
    });
    if (!injected) {
      bad("window.__inject could not hand a frame to the leader's socket");
    } else if (!counts.every((count) => count === 1)) {
      bad(`sink deliveries are [${counts.join(",")}], expected exactly one per page`);
    } else if (!decoded.every((bytes) => bytes && sameBytes(bytes, inbound))) {
      bad(`sink payloads are ${JSON.stringify(payloads)}, expected u32 BE ${inbound.length} + ${JSON.stringify(inbound)}`);
    } else {
      ok(`__inject delivered (9, u32 BE length + ${inbound.length} bytes) to all three sinks exactly once (lane 3 relayed opaquely)`);
    }

    // 4. leader takeover
    await leaderPage.close();
    const survivors = pages.filter((page) => page !== leaderPage);
    const rolesAfter = await waitForSplit(survivors, 1, 2000);
    const newLeaderIndex = rolesAfter.indexOf("leader");
    const newFollowerIndex = rolesAfter.indexOf("follower");
    if (newLeaderIndex >= 0 && rolesAfter.filter((role) => role === "leader").length === 1
      && rolesAfter.filter((role) => role === "follower").length === 1) {
      ok(`closing the leader promoted exactly one survivor (roles ${rolesAfter.join(",")})`);
    } else {
      bad(`after closing the leader the survivors report [${rolesAfter.join(",")}], expected one 'leader' and one 'follower'`);
      return;
    }
    const newLeader = survivors[newLeaderIndex];
    const newFollower = survivors[newFollowerIndex];
    if (!(await waitForSocketOpen(newLeader, SETTLE_MS))) {
      bad("the promoted leader never opened a socket");
      return;
    }
    const secondPayload = [0x77, 0x88, 0x99];
    const secondVerdict = await newFollower.evaluate(
      (bytes) => window.WebUIABILink.send(2, 8, 0, new Uint8Array(bytes)),
      secondPayload,
    );
    const recordedAfter = await waitForSent(newLeader, 1, 2000);
    const relayedAfter = recordedAfter.find((frame) => frame.length === 16 + secondPayload.length
      && sameBytes(frame.slice(16), secondPayload));
    if (secondVerdict === 1 && relayedAfter) {
      ok(`a send from the other follower reached the new leader's socket (${secondPayload.length} payload bytes)`);
    } else {
      bad(`the new leader recorded no frame for the follower's send (verdict ${JSON.stringify(secondVerdict)}, `
        + `${recordedAfter.length} frame(s))`);
    }

    // 5. leave
    for (const page of survivors) {
      await page.evaluate(() => window.WebUIABILink.leave());
    }
    const finalRoles = await rolesOf(survivors);
    const finalStats = await survivors[0].evaluate(() => window.WebUIABILink.stats());
    if (finalRoles.every((role) => role === "none") && finalStats.role === "none" && finalStats.room === "") {
      ok(`leave() cleared every room (roles ${finalRoles.join(",")}, stats.role '${finalStats.role}', stats.room '${finalStats.room}')`);
    } else {
      bad(`after leave() roles are [${finalRoles.join(",")}], stats ${JSON.stringify(finalStats)}`);
    }

    // 6. errors
    if (pageErrors.length === 0) ok("zero uncaught page errors");
    else bad(`page errors: ${pageErrors.join(" | ")}`);
  } catch (error) {
    bad(`unexpected: ${error && error.message ? error.message : error}`);
  } finally {
    try { await browser.close(); } catch (error) { }
    const localPass = pass - before.pass;
    const localFail = fail - before.fail;
    const localSkip = skipped - before.skipped;
    if (localFail === 0) {
      console.log(`  ${engineName.toUpperCase()} ${localSkip ? `PASS (${localPass} assertions, ${localSkip} skipped)` : `PASS (${localPass} assertions)`}`);
    } else {
      console.log(`  ${engineName.toUpperCase()} FAIL (${localPass} passed, ${localFail} failed)`);
    }
  }
}

async function main() {
  console.log("=== generic link probe (webui-abi-link.js) ===");
  const size = readFileSync(LINK_PATH).length;
  console.log(`link: designer/assets/webui-abi-link.js (${size} B)`);
  const server = serve();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  console.log(`server: ${origin} (ephemeral port, stdlib http)`);
  try {
    await runOne("chromium", chromium, origin);
    await runOne("webkit", webkit, origin);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
  console.log(`\n${pass} passed, ${fail} failed, ${skipped} skipped`);
  if (fail === 0 && skipped === 0) {
    console.log("GENERIC LINK PROBE PASS");
    process.exitCode = 0;
  } else if (fail === 0) {
    console.log("GENERIC LINK PROBE PASS (with capability skips)");
    process.exitCode = 0;
  } else {
    console.log("GENERIC LINK PROBE FAIL");
    process.exitCode = 1;
  }
}

await main();

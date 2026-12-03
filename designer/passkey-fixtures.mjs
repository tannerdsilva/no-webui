#!/usr/bin/env node
// designer/passkey-fixtures.mjs — generate the committed webauthn fixtures.
//
// serves one inline page from http://localhost:9096 (a fixed origin: the
// fixtures record it in clientDataJSON), adds a CDP virtual authenticator to
// headless Chromium, runs `navigator.credentials.create` then `.get`, and
// writes the `PublicKeyCredential.toJSON()` payloads the wire types parse.
//
// the public key is derived independently: `WebAuthn.getCredentials` hands
// back the virtual authenticator's pkcs#8 private key, and node:crypto derives
// the jwk from it — never from the attestation object. `--check` verifies the
// committed assertion signature against exactly that key.
//
// usage:
//   node designer/passkey-fixtures.mjs          # write the fixtures
//   node designer/passkey-fixtures.mjs --check  # re-run the browser, verify
//                                               # the committed bytes, write none

import crypto from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const FIXTURES = join(ROOT, "Tests", "WebUIPasskeyTests", "Fixtures");
const PORT = 9096;
const HOST = "localhost";
const ORIGIN = `http://${HOST}:${PORT}`;
// a webauthn rp id is a domain string, not an ip literal: chromium refuses
// `127.0.0.1` with "This is an invalid domain." `localhost` is the loopback
// domain the browser accepts, and the origin host must be the same string.
const RP_ID = "localhost";
const RP_NAME = "WebUI Fixtures";
const USER_ID = Buffer.from("fixture-user", "utf8");
const REGISTRATION_CHALLENGE = 0x5a;
const ASSERTION_CHALLENGE = 0xa5;

let checks = 0;
let failures = 0;
const pass = (message) => {
	checks++;
	console.log(`  PASS ${message}`);
};
const fail = (message) => {
	failures++;
	console.log(`  FAIL ${message}`);
};

const PAGE = `<!doctype html>
<meta charset="utf-8">
<title>webui passkey fixtures</title>
<body>fixture page</body>`;

const b64url = (buffer) => Buffer.from(buffer).toString("base64url");
const b64urlDecode = (text) => Buffer.from(text, "base64url");
const filledChallenge = (byte) => Buffer.alloc(32, byte);

// MARK: - the browser flow

async function servePage() {
	const server = createServer((request, response) => {
		if (request.url !== "/") {
			response.writeHead(404);
			response.end();
			return;
		}
		response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
		response.end(PAGE);
	});
	await new Promise((resolve, reject) => {
		server.once("error", (error) => {
			if (error.code === "EADDRINUSE") {
				reject(new Error(
					`port ${PORT} is in use — stop whatever is listening ` +
					`(lsof -nP -iTCP:${PORT} -sTCP:LISTEN) and retry`,
				));
				return;
			}
			reject(error);
		});
		server.listen(PORT, HOST, resolve);
	});
	return server;
}

/// run create + get in one page, and read the private key back over CDP.
async function browserFlow() {
	const server = await servePage();
	let browser = null;
	try {
		browser = await chromium.launch();
		const context = await browser.newContext();
		const page = await context.newPage();
		await page.goto(`${ORIGIN}/`, { waitUntil: "domcontentloaded" });
		pass(`page loaded from ${ORIGIN}`);

		const session = await context.newCDPSession(page);
		await session.send("WebAuthn.enable");
		const { authenticatorId } = await session.send("WebAuthn.addVirtualAuthenticator", {
			options: {
				protocol: "ctap2",
				transport: "internal",
				hasResidentKey: true,
				hasUserVerification: true,
				isUserVerified: true,
				automaticPresenceSimulation: true,
			},
		});
		pass(`virtual authenticator added (${authenticatorId.slice(0, 8)}…, ctap2/internal)`);

		const { registration, assertion } = await page.evaluate(async (input) => {
			const encode = (buffer) => {
				const bytes = new Uint8Array(buffer);
				let binary = "";
				for (const byte of bytes) binary += String.fromCharCode(byte);
				return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
			};
			const challenge = (byte) => {
				const bytes = new Uint8Array(32);
				bytes.fill(byte);
				return bytes;
			};
			const userID = Uint8Array.from(input.userID);

			const created = await navigator.credentials.create({
				publicKey: {
					rp: { id: input.rpID, name: input.rpName },
					user: { id: userID, name: "fixture", displayName: "WebUI Fixture" },
					challenge: challenge(input.registrationChallenge),
					pubKeyCredParams: [{ type: "public-key", alg: -7 }],
					authenticatorSelection: {
						residentKey: "required",
						userVerification: "required",
					},
					attestation: "none",
					timeout: 60_000,
				},
			});

			const registration = {
				id: created.id,
				rawId: encode(created.rawId),
				type: created.type,
				authenticatorAttachment: created.authenticatorAttachment,
				clientExtensionResults: created.getClientExtensionResults(),
				response: {
					clientDataJSON: encode(created.response.clientDataJSON),
					attestationObject: encode(created.response.attestationObject),
					transports: created.response.getTransports(),
				},
			};

			const asserted = await navigator.credentials.get({
				publicKey: {
					challenge: challenge(input.assertionChallenge),
					rpId: input.rpID,
					allowCredentials: [{ type: "public-key", id: created.rawId }],
					userVerification: "required",
					timeout: 60_000,
				},
			});

			const assertion = {
				id: asserted.id,
				rawId: encode(asserted.rawId),
				type: asserted.type,
				authenticatorAttachment: asserted.authenticatorAttachment,
				clientExtensionResults: asserted.getClientExtensionResults(),
				response: {
					clientDataJSON: encode(asserted.response.clientDataJSON),
					authenticatorData: encode(asserted.response.authenticatorData),
					signature: encode(asserted.response.signature),
					userHandle: asserted.response.userHandle
						? encode(asserted.response.userHandle)
						: null,
				},
			};

			return { registration, assertion };
		}, {
			rpID: RP_ID,
			rpName: RP_NAME,
			userID: Array.from(USER_ID),
			registrationChallenge: REGISTRATION_CHALLENGE,
			assertionChallenge: ASSERTION_CHALLENGE,
		});
		pass("navigator.credentials.create returned a credential");
		pass("navigator.credentials.get returned an assertion");

		const { credentials } = await session.send("WebAuthn.getCredentials", { authenticatorId });
		if (credentials.length !== 1) {
			throw new Error(`expected one virtual credential, got ${credentials.length}`);
		}
		const stored = credentials[0];
		const publicKey = publicKeyFromPKCS8(stored.privateKey);
		pass(`public key derived from the pkcs#8 private key (signCount ${stored.signCount})`);

		return {
			registration,
			assertion,
			publicKey,
			signCount: stored.signCount,
			chromiumVersion: browser.version(),
		};
	} finally {
		await browser?.close();
		await new Promise((resolve) => server.close(resolve));
	}
}

/// derive the p-256 public key from the virtual authenticator's pkcs#8 der.
function publicKeyFromPKCS8(base64DER) {
	const privateKey = crypto.createPrivateKey({
		key: Buffer.from(base64DER, "base64"),
		format: "der",
		type: "pkcs8",
	});
	const jwk = crypto.createPublicKey(privateKey).export({ format: "jwk" });
	if (jwk.kty !== "EC" || jwk.crv !== "P-256" || !jwk.x || !jwk.y) {
		throw new Error(`unexpected jwk from the virtual authenticator: ${jwk.kty}/${jwk.crv}`);
	}
	return {
		alg: -7,
		x: b64urlDecode(jwk.x).toString("hex"),
		y: b64urlDecode(jwk.y).toString("hex"),
	};
}

// MARK: - verification

/// the public key as a node key object.
function keyObject(publicKey) {
	return crypto.createPublicKey({
		key: {
			kty: "EC",
			crv: "P-256",
			x: b64url(Buffer.from(publicKey.x, "hex")),
			y: b64url(Buffer.from(publicKey.y, "hex")),
		},
		format: "jwk",
	});
}

/// verify a webauthn assertion signature over `authData || sha256(clientDataJSON)`.
///
/// node has no prehashed ec door — `crypto.verify(null, digest, …)` hashes the
/// digest a second time and fails — so the reconstructed message is handed to
/// the `sha256` algorithm, which computes exactly the digest webauthn signed.
function verifyAssertion(assertion, publicKey, label) {
	const response = assertion.response;
	const clientDataJSON = b64urlDecode(response.clientDataJSON);
	const authenticatorData = b64urlDecode(response.authenticatorData);
	const signature = b64urlDecode(response.signature);
	const clientDataHash = crypto.createHash("sha256").update(clientDataJSON).digest();
	const signedMessage = Buffer.concat([authenticatorData, clientDataHash]);
	const holds = crypto.verify(
		"sha256",
		signedMessage,
		{ key: keyObject(publicKey), dsaEncoding: "der" },
		signature,
	);
	if (holds) pass(`${label}: signature verifies over authData || sha256(clientDataJSON)`);
	else fail(`${label}: signature does not verify`);
}

/// the checks every committed fixture pair must satisfy.
function checkCommitted(registration, assertion, publicKey, label) {
	if (registration.rawId === assertion.rawId) pass("registration and assertion name one credential id");
	else fail(`credential ids disagree: ${registration.rawId} != ${assertion.rawId}`);

	const registrationClientData = JSON.parse(b64urlDecode(registration.response.clientDataJSON).toString("utf8"));
	const assertionClientData = JSON.parse(b64urlDecode(assertion.response.clientDataJSON).toString("utf8"));

	if (registrationClientData.type === "webauthn.create") pass("registration clientData type is webauthn.create");
	else fail(`registration clientData type is ${registrationClientData.type}`);

	if (assertionClientData.type === "webauthn.get") pass("assertion clientData type is webauthn.get");
	else fail(`assertion clientData type is ${assertionClientData.type}`);

	for (const [label, clientData] of [
		["registration", registrationClientData],
		["assertion", assertionClientData],
	]) {
		if (clientData.origin === ORIGIN) pass(`${label} clientData origin is ${ORIGIN}`);
		else fail(`${label} clientData origin is ${clientData.origin}, expected ${ORIGIN}`);
	}

	const registrationChallenge = b64urlDecode(registrationClientData.challenge);
	if (registrationChallenge.equals(filledChallenge(REGISTRATION_CHALLENGE))) {
		pass(`registration challenge is 32 bytes of 0x${REGISTRATION_CHALLENGE.toString(16)}`);
	} else {
		fail(`registration challenge is ${registrationChallenge.toString("hex")}`);
	}

	const assertionChallenge = b64urlDecode(assertionClientData.challenge);
	if (assertionChallenge.equals(filledChallenge(ASSERTION_CHALLENGE))) {
		pass(`assertion challenge is 32 bytes of 0x${ASSERTION_CHALLENGE.toString(16)}`);
	} else {
		fail(`assertion challenge is ${assertionChallenge.toString("hex")}`);
	}

	if (publicKey.alg === -7) pass("public key declares alg -7 (es256)");
	else fail(`public key alg is ${publicKey.alg}`);

	verifyAssertion(assertion, publicKey, label);
}

// MARK: - main

async function writeFixtures(flow) {
	await writeFile(
		join(FIXTURES, "registration.json"),
		JSON.stringify(flow.registration, null, 2) + "\n",
	);
	pass("wrote registration.json");
	await writeFile(
		join(FIXTURES, "assertion.json"),
		JSON.stringify(flow.assertion, null, 2) + "\n",
	);
	pass("wrote assertion.json");
	await writeFile(
		join(FIXTURES, "public-key.json"),
		JSON.stringify(flow.publicKey, null, 2) + "\n",
	);
	pass("wrote public-key.json");

	const readme = `# webauthn fixtures

generated by \`node designer/passkey-fixtures.mjs\` against Chromium
${flow.chromiumVersion} with a cdp virtual authenticator (\`ctap2\`, \`internal\`
transport, resident key, verified user). \`node designer/passkey-fixtures.mjs
--check\` re-runs the browser and asserts the committed fixtures still parse
and verify.

| fact | value |
|---|---|
| rp id | \`${RP_ID}\` |
| origin | \`${ORIGIN}\` |
| registration challenge | 32 bytes of \`0x5a\` |
| assertion challenge | 32 bytes of \`0xa5\` |

the files in this directory are replaced by that command; do not hand-edit.
`;
	await writeFile(join(FIXTURES, "README.md"), readme);
	pass("wrote README.md");
}

async function main() {
	const check = process.argv.includes("--check");
	console.log(`=== passkey fixtures (${check ? "--check" : "generate"}) ===`);

	const flow = await browserFlow();
	console.log(`chromium ${flow.chromiumVersion}`);
	verifyAssertion(flow.assertion, flow.publicKey, "fresh browser run");

	if (check) {
		const committed = {
			registration: JSON.parse(await readFile(join(FIXTURES, "registration.json"), "utf8")),
			assertion: JSON.parse(await readFile(join(FIXTURES, "assertion.json"), "utf8")),
			publicKey: JSON.parse(await readFile(join(FIXTURES, "public-key.json"), "utf8")),
		};
		pass("read the committed fixtures (no file was written)");
		checkCommitted(committed.registration, committed.assertion, committed.publicKey, "committed fixture");
		if (failures > 0) {
			console.log(`FIXTURES CHECK FAIL (${checks} checks, ${failures} failed)`);
			process.exit(1);
		}
		console.log(`FIXTURES CHECK PASS (${checks} checks)`);
		return;
	}

	checkCommitted(flow.registration, flow.assertion, flow.publicKey, "fresh fixture");
	await writeFixtures(flow);
	if (failures > 0) {
		console.log(`FIXTURES FAIL (${checks} checks, ${failures} failed)`);
		process.exit(1);
	}
	console.log(`FIXTURES PASS (${checks} checks)`);
}

main().catch((error) => {
	console.log(`  FAIL ${error.message}`);
	console.log("FIXTURES FAIL");
	process.exit(1);
});

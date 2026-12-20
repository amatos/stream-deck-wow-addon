import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

import {
	clientMac,
	type Direction,
	envelopeMac,
	macsEqual,
	normalise,
	SCRYPT,
	secretKey,
	serverMac,
	sessionKey,
} from "../src/auth";

/** The shared test vectors, which the helper's tests also use. */
const v = JSON.parse(readFileSync(join(__dirname, "../../docs/deck-protocol-vectors.json"), "utf8"));
const b64 = (s: string) => Buffer.from(s, "base64");
const key = b64(v.key);
const nh = b64(v.helperNonce);
const np = b64(v.pluginNonce);

describe("protocol v2 cryptography", () => {
	it("normalises the words", () => {
		for (const n of v.normalisation) expect(normalise(n.input)).toBe(n.output);
		expect(normalise(v.secret)).toBe(v.secret);
	});

	it("uses the specified scrypt parameters", () => {
		expect(SCRYPT).toEqual(v.scrypt);
	});

	it("derives the secret key", async () => {
		const derived = await secretKey(v.normalisation[0].input, b64(v.salt));
		expect(derived.toString("base64")).toBe(v.key);
	});

	it("computes the handshake MACs and the session key", () => {
		expect(clientMac(key, nh, np).toString("base64")).toBe(v.clientMac);
		expect(serverMac(key, nh, np).toString("base64")).toBe(v.serverMac);
		expect(sessionKey(key, nh, np).toString("base64")).toBe(v.sessionKey);
		// New nonces on another connection give a different MAC.
		expect(clientMac(key, np, nh).toString("base64")).not.toBe(v.clientMac);
	});

	it("signs envelopes", () => {
		const session = b64(v.sessionKey);
		for (const e of v.envelopes) {
			const direction = e.direction as Direction;
			expect(envelopeMac(session, direction, e.seq, e.msg).toString("base64")).toBe(e.mac);
			// A replayed sequence number, a reflected frame or a changed message gives another MAC.
			const other: Direction = direction === "H" ? "P" : "H";
			expect(envelopeMac(session, direction, e.seq + 1, e.msg).toString("base64")).not.toBe(e.mac);
			expect(envelopeMac(session, other, e.seq, e.msg).toString("base64")).not.toBe(e.mac);
			expect(envelopeMac(session, direction, e.seq, e.msg + " ").toString("base64")).not.toBe(e.mac);
		}
	});

	it("compares MACs", () => {
		expect(macsEqual(b64(v.clientMac), b64(v.clientMac))).toBe(true);
		expect(macsEqual(b64(v.clientMac), b64(v.serverMac))).toBe(false);
		expect(macsEqual(b64(v.clientMac), Buffer.alloc(0))).toBe(false);
	});
});

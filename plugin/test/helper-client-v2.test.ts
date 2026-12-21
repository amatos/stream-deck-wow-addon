import { describe, expect, it, vi } from "vitest";

import { clientMac, envelopeMac, serverMac, sessionKey } from "../src/auth";
import { HelperClient, type Target } from "../src/helper-client";
import { envelopeMessage } from "../src/protocol";
import { type FakeSocket, flush, Harness } from "./fakes";

const KEY = Buffer.alloc(32, 9);
const SALT = Buffer.alloc(16, 1);
const NH = Buffer.alloc(32, 2);
const NP = Buffer.alloc(32, 3);
const SESSION = sessionKey(KEY, NH, NP);
const SECRET = "abacus-bagel-cactus-dolphin-eclipse-fossil";

const b64 = (b: Buffer) => b.toString("base64");

function setup(target: Target | "not-found" = { url: "ws://deck-pc:47811", remote: true, secret: SECRET }) {
	const h = new Harness();
	let current = target;
	const deriveKey = vi.fn(async (words: string) => (words === SECRET ? KEY : Buffer.alloc(32, 7)));
	const client = new HelperClient({
		locate: async () => current,
		createSocket: h.createSocket,
		reconnectDelayMs: 500,
		setTimer: h.setTimer,
		clearTimer: h.clearTimer,
		deriveKey,
		randomNonce: () => NP,
	});
	const statuses: string[] = [];
	client.onStatus((s) => statuses.push(s));
	return { h, client, statuses, deriveKey, retarget: (t: Target | "not-found") => (current = t) };
}

/** The helper's side of the handshake, up to and including `welcome`. */
async function handshake(socket: FakeSocket, welcomeMac = serverMac(KEY, NH, NP)): Promise<void> {
	socket.open();
	socket.receive({ type: "hello", version: 2, auth: "hmac-sha256", salt: b64(SALT), nonce: b64(NH) });
	await flush();
	socket.receive({ type: "welcome", mac: b64(welcomeMac) });
	await flush();
}

function signed(seq: number, message: object, key = SESSION): string {
	const msg = JSON.stringify(message);
	return envelopeMessage({ seq, msg, mac: envelopeMac(key, "H", seq, msg) });
}

describe("HelperClient, protocol version 2", () => {
	it("proves it knows the secret, checks the helper's proof, then signs everything", async () => {
		const { h, client, statuses } = setup();
		client.start();
		await flush();
		expect(h.last.url).toBe("ws://deck-pc:47811");
		h.last.open();
		h.last.receive({ type: "hello", version: 2, auth: "hmac-sha256", salt: b64(SALT), nonce: b64(NH) });
		await flush();
		expect(JSON.parse(h.last.sent[0]!)).toEqual({ type: "auth", nonce: b64(NP), mac: b64(clientMac(KEY, NH, NP)) });
		expect(client.connected).toBe(false);

		h.last.receive({ type: "welcome", mac: b64(serverMac(KEY, NH, NP)) });
		await flush();
		expect(client.connected).toBe(true);
		expect(statuses).toEqual(["connected"]);

		// Bare slots are ignored once authenticated; signed ones count.
		h.last.receive(signed(0, { type: "slot", slot: 4, image: "FOUR" }));
		h.last.receive(signed(1, { type: "slot", slot: 5, image: "FIVE" }));
		expect([...client.images]).toEqual([
			[4, "FOUR"],
			[5, "FIVE"],
		]);

		expect(client.press(12)).toBe(true);
		expect(client.press(13)).toBe(true);
		const presses = h.last.sent.slice(1).map((t) => JSON.parse(t) as { seq: number; msg: string; mac: string });
		expect(presses.map((p) => [p.seq, JSON.parse(p.msg)])).toEqual([
			[0, { type: "press", slot: 12 }],
			[1, { type: "press", slot: 13 }],
		]);
		for (const p of presses) expect(p.mac).toBe(b64(envelopeMac(SESSION, "P", p.seq, p.msg)));
	});

	it("closes on a bad signature, a replay or a bare message, then reconnects", async () => {
		for (const frame of [
			signed(0, { type: "slot", slot: 1, image: "X" }, Buffer.alloc(32, 5)),
			signed(1, { type: "slot", slot: 1, image: "X" }),
			JSON.stringify({ type: "slot", slot: 1, image: "X" }),
		]) {
			const { h, client } = setup();
			client.start();
			await flush();
			await handshake(h.last);
			h.last.receive(frame);
			expect(h.last.closed).toBe(true);
			expect(client.images.size).toBe(0);
			expect(h.timers).toHaveLength(1);
		}
	});

	it("needs a secret before it connects to a helper that asks for one", async () => {
		const { h, client, statuses } = setup({ url: "ws://deck-pc:47811", remote: true });
		client.start();
		await flush();
		h.last.open();
		h.last.receive({ type: "hello", version: 2, auth: "hmac-sha256", salt: b64(SALT), nonce: b64(NH) });
		await flush();
		expect(statuses.at(-1)).toBe("needs-secret");
		expect(h.last.closed).toBe(true);
		expect(h.timers).toHaveLength(0);
	});

	it("stops on a wrong secret until the settings change", async () => {
		const { h, client, statuses, retarget } = setup({ url: "ws://deck-pc:47811", remote: true, secret: "wrong" });
		client.start();
		await flush();
		h.last.open();
		h.last.receive({ type: "hello", version: 2, auth: "hmac-sha256", salt: b64(SALT), nonce: b64(NH) });
		await flush();
		h.last.receive({ type: "error", code: "auth-failed" });
		h.last.close();
		expect(statuses.at(-1)).toBe("wrong-secret");
		expect(h.timers).toHaveLength(0);

		retarget({ url: "ws://deck-pc:47811", remote: true, secret: SECRET });
		client.restart();
		await flush();
		await handshake(h.last);
		expect(client.connected).toBe(true);
	});

	it("waits a minute when the helper rate-limits it", async () => {
		const { h, client, statuses } = setup();
		client.start();
		await flush();
		h.last.open();
		h.last.receive({ type: "error", code: "rate-limited" });
		h.last.close();
		expect(statuses.at(-1)).toBe("rate-limited");
		expect(h.timers.map((t) => t.ms)).toEqual([60_000]);
		h.runTimers();
		await flush();
		expect(h.sockets).toHaveLength(2);
	});

	it("reconnects as usual after a handshake timeout", async () => {
		const { h, client, statuses } = setup();
		client.start();
		await flush();
		h.last.open();
		h.last.receive({ type: "error", code: "timeout" });
		h.last.close();
		expect(statuses.at(-1)).toBe("unreachable");
		expect(h.timers.map((t) => t.ms)).toEqual([500]);
	});

	it("refuses a helper that can't prove it knows the secret", async () => {
		const { h, client, statuses } = setup();
		client.start();
		await flush();
		await handshake(h.last, Buffer.alloc(32, 4));
		expect(client.connected).toBe(false);
		expect(statuses.at(-1)).toBe("impostor");
		expect(h.timers).toHaveLength(0);
	});

	it("says a version 1 helper on another computer is too old", async () => {
		const { h, client, statuses } = setup();
		client.start();
		await flush();
		h.last.ready(1);
		expect(statuses.at(-1)).toBe("too-old");
		expect(client.connected).toBe(false);
	});

	it("accepts a version 2 helper that skips the handshake for this computer", async () => {
		const { h, client } = setup({ url: "ws://localhost:47811", remote: true });
		client.start();
		await flush();
		h.last.ready(2);
		expect(client.connected).toBe(true);
		h.last.receive({ type: "slot", slot: 0, image: "A" });
		expect(client.images.get(0)).toBe("A");
	});

	it("derives the key once per secret and salt", async () => {
		const { h, client, deriveKey } = setup();
		client.start();
		await flush();
		await handshake(h.last);
		h.last.fail();
		h.runTimers();
		await flush();
		await handshake(h.last);
		expect(client.connected).toBe(true);
		expect(deriveKey).toHaveBeenCalledTimes(1);
	});

	it("treats a failed key derivation as a wrong secret", async () => {
		const { h, client, statuses, deriveKey } = setup();
		deriveKey.mockRejectedValueOnce(new Error("no memory"));
		client.start();
		await flush();
		h.last.open();
		h.last.receive({ type: "hello", version: 2, auth: "hmac-sha256", salt: b64(SALT), nonce: b64(NH) });
		await flush();
		expect(statuses.at(-1)).toBe("wrong-secret");
	});

	it("reports a helper whose name doesn't resolve, and retries", async () => {
		const { h, client, statuses, retarget } = setup("not-found");
		client.start();
		await flush();
		expect(statuses.at(-1)).toBe("not-found");
		expect(h.sockets).toHaveLength(0);
		retarget({ url: "ws://deck-pc:47811", remote: true, secret: SECRET });
		h.runTimers();
		await flush();
		expect(h.sockets).toHaveLength(1);
	});

	it("treats a failing lookup as not found", async () => {
		const h = new Harness();
		const client = new HelperClient({
			locate: () => Promise.reject(new Error("boom")),
			createSocket: h.createSocket,
			setTimer: h.setTimer,
			clearTimer: h.clearTimer,
		});
		client.start();
		await flush();
		expect(client.status).toBe("not-found");
	});

	it("ignores a lookup that finishes after the client stopped", async () => {
		const h = new Harness();
		let finish!: (t: Target) => void;
		const client = new HelperClient({
			locate: () => new Promise((resolve) => (finish = resolve)),
			createSocket: h.createSocket,
			setTimer: h.setTimer,
			clearTimer: h.clearTimer,
		});
		client.start();
		client.stop();
		finish({ url: "ws://x", remote: false });
		await flush();
		expect(h.sockets).toHaveLength(0);
	});
});

import { createHmac, scrypt, timingSafeEqual } from "node:crypto";

/**
 * The cryptography of protocol version 2 (docs/deck-protocol-v2.md §3–5): the key derived from
 * the shared secret, the handshake MACs, the session key and signed envelopes.
 */

/** scrypt parameters (§3.3). They need 128 MiB of memory. */
export const SCRYPT = { N: 1 << 17, r: 8, p: 1, length: 32 } as const;

/** Which side sent a frame: "H" for helper to plugin, "P" for plugin to helper. */
export type Direction = "H" | "P";

/** Lowercases the words, trims them, and turns every run of whitespace and hyphens into one hyphen (§3.2). */
export function normalise(words: string): string {
	return words
		.toLowerCase()
		.split(/[\s-]+/)
		.filter((w) => w !== "")
		.join("-");
}

/** The secret key K: scrypt of the normalised words (§3.3). Slow, so derive it once per secret. */
export function secretKey(words: string, salt: Buffer): Promise<Buffer> {
	return new Promise((resolve, reject) => {
		scrypt(
			normalise(words),
			salt,
			SCRYPT.length,
			// Node's default memory limit of 32 MiB is too low for these parameters.
			{ N: SCRYPT.N, r: SCRYPT.r, p: SCRYPT.p, maxmem: 256 * 1024 * 1024 },
			(error, key) => (error ? reject(error) : resolve(key)),
		);
	});
}

function hmac(key: Buffer, ...parts: Buffer[]): Buffer {
	const h = createHmac("sha256", key);
	for (const part of parts) h.update(part);
	return h.digest();
}

function handshakeMac(key: Buffer, label: string, helperNonce: Buffer, pluginNonce: Buffer): Buffer {
	return hmac(key, Buffer.from(label, "ascii"), helperNonce, pluginNonce);
}

/** Mc, which proves the plugin knows the secret. */
export function clientMac(key: Buffer, helperNonce: Buffer, pluginNonce: Buffer): Buffer {
	return handshakeMac(key, "wowbars-v2 client", helperNonce, pluginNonce);
}

/** Ms, which proves the helper knows the secret. */
export function serverMac(key: Buffer, helperNonce: Buffer, pluginNonce: Buffer): Buffer {
	return handshakeMac(key, "wowbars-v2 server", helperNonce, pluginNonce);
}

/** S, the key that signs this connection's envelopes. */
export function sessionKey(key: Buffer, helperNonce: Buffer, pluginNonce: Buffer): Buffer {
	return handshakeMac(key, "wowbars-v2 session", helperNonce, pluginNonce);
}

/** An envelope's MAC: HMAC(S, D ‖ seq ‖ msg), with seq as a big-endian unsigned 64-bit integer (§5). */
export function envelopeMac(session: Buffer, direction: Direction, seq: number, msg: string): Buffer {
	const seqBytes = Buffer.alloc(8);
	seqBytes.writeBigUInt64BE(BigInt(seq));
	return hmac(session, Buffer.from(direction, "ascii"), seqBytes, Buffer.from(msg, "utf8"));
}

/** Compares two MACs in constant time. */
export function macsEqual(a: Buffer, b: Buffer): boolean {
	return a.length === b.length && timingSafeEqual(a, b);
}

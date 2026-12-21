import { SLOT_COUNT } from "./slots";

/** Messages between the helper app and this plugin (docs/deck-protocol-v2.md). */
export const DEFAULT_PORT = 47811;
export const DEFAULT_URL = `ws://127.0.0.1:${DEFAULT_PORT}`;

/** How the helper asks the plugin to authenticate (§4). */
export type HelloAuth = { kind: "none" } | { kind: "hmac"; salt: Buffer; nonce: Buffer };

export type HelperMessage =
	| { type: "hello"; version: number; auth: HelloAuth }
	| { type: "slot"; slot: number; image: string }
	| { type: "welcome"; mac: Buffer }
	| { type: "error"; code: string };

/** A signed frame (§5). */
export type Envelope = { seq: number; msg: string; mac: Buffer };

function parseObject(text: string): Record<string, unknown> | undefined {
	let value: unknown;
	try {
		value = JSON.parse(text);
	} catch {
		return undefined;
	}
	if (typeof value !== "object" || value === null || Array.isArray(value)) return undefined;
	return value as Record<string, unknown>;
}

const BASE64 = /^[A-Za-z0-9+/]*={0,2}$/;

function bytes(value: unknown): Buffer | undefined {
	return typeof value === "string" && BASE64.test(value) ? Buffer.from(value, "base64") : undefined;
}

/** Parses a helper message; undefined for anything malformed or unknown. */
export function parseHelperMessage(text: string): HelperMessage | undefined {
	const m = parseObject(text);
	if (!m) return undefined;
	if (m.type === "hello" && typeof m.version === "number") {
		// Version 1 has no auth field: it never authenticates.
		if (m.auth !== "hmac-sha256") return { type: "hello", version: m.version, auth: { kind: "none" } };
		const salt = bytes(m.salt);
		const nonce = bytes(m.nonce);
		if (!salt || !nonce) return undefined;
		return { type: "hello", version: m.version, auth: { kind: "hmac", salt, nonce } };
	}
	if (
		m.type === "slot" &&
		typeof m.slot === "number" &&
		Number.isInteger(m.slot) &&
		m.slot >= 0 &&
		m.slot < SLOT_COUNT &&
		typeof m.image === "string"
	) {
		return { type: "slot", slot: m.slot, image: m.image };
	}
	if (m.type === "welcome") {
		const mac = bytes(m.mac);
		return mac ? { type: "welcome", mac } : undefined;
	}
	if (m.type === "error" && typeof m.code === "string") return { type: "error", code: m.code };
	return undefined;
}

/** Parses a signed frame; undefined if it isn't one. The MAC is checked separately. */
export function parseEnvelope(text: string): Envelope | undefined {
	const m = parseObject(text);
	if (!m || typeof m.seq !== "number" || !Number.isSafeInteger(m.seq) || m.seq < 0) return undefined;
	const mac = bytes(m.mac);
	if (typeof m.msg !== "string" || !mac) return undefined;
	return { seq: m.seq, msg: m.msg, mac };
}

export function pressMessage(slot: number): string {
	return JSON.stringify({ type: "press", slot });
}

export function authMessage(nonce: Buffer, mac: Buffer): string {
	return JSON.stringify({ type: "auth", nonce: nonce.toString("base64"), mac: mac.toString("base64") });
}

export function envelopeMessage(envelope: Envelope): string {
	return JSON.stringify({ seq: envelope.seq, msg: envelope.msg, mac: envelope.mac.toString("base64") });
}

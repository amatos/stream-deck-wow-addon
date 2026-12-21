import type { HelperClient, Status, Target } from "./helper-client";
import type { Location } from "./mdns";
import { DEFAULT_PORT, DEFAULT_URL } from "./protocol";

/**
 * Where the helper is, in the plugin's global settings (docs/deck-protocol-v2.md §2). Names only,
 * never a resolved address, so they're looked up again on every reconnect.
 * - Neither `instance` nor `host`: the helper on this computer.
 * - `instance`: a helper found over mDNS, by its instance name.
 * - `host`: a host name or IP address the user typed, optionally with ":port".
 * `secret` is the six words, kept in plain text: plugins have no secrets API (§3.4).
 */
export type ConnectionSettings = { instance?: string; host?: string; secret?: string };

function text(value: unknown): string | undefined {
	return typeof value === "string" && value.trim() !== "" ? value.trim() : undefined;
}

/** Settings from Stream Deck, which may hold anything; empty fields are left out. */
export function normaliseConnection(raw: unknown): ConnectionSettings {
	const r = (typeof raw === "object" && raw !== null ? raw : {}) as Record<string, unknown>;
	const instance = text(r.instance);
	const host = instance ? undefined : text(r.host);
	const secret = text(r.secret);
	return { ...(instance && { instance }), ...(host && { host }), ...(secret && { secret }) };
}

/** A WebSocket URL for a typed host: "deck-pc", "192.0.2.4:5000", "fe80::1" or "[fe80::1]:5000". */
export function hostURL(host: string): string {
	const bracketed = /^\[([^\]]+)\](?::(\d+))?$/.exec(host);
	if (bracketed) return `ws://[${bracketed[1]}]:${bracketed[2] ?? DEFAULT_PORT}`;
	if (host.split(":").length > 2) return `ws://[${host}]:${DEFAULT_PORT}`;
	const [name, port] = host.split(":");
	return `ws://${name}:${port || DEFAULT_PORT}`;
}

/** Finds the helper the settings name; `resolve` looks up an mDNS instance name. */
export async function locate(
	settings: ConnectionSettings,
	resolve: (instance: string) => Promise<Location | undefined>,
): Promise<Target | "not-found"> {
	const secret = settings.secret;
	if (settings.instance) {
		const found = await resolve(settings.instance);
		if (!found) return "not-found";
		return { url: `ws://${found.host}:${found.port}`, remote: true, secret };
	}
	if (settings.host) return { url: hostURL(settings.host), remote: true, secret };
	return { url: DEFAULT_URL, remote: false, secret };
}

/** What the property inspector says for each status (§7). */
export const STATUS_TEXT: Record<Status, string> = {
	connecting: "Connecting…",
	connected: "Connected",
	"not-found": "Helper not found. Is it running, in network mode, on this network?",
	unreachable: "Can't reach the helper. Is it running? On another computer, check its firewall.",
	"needs-secret": "This helper needs its secret.",
	"wrong-secret": "Wrong secret: check the six words the helper shows.",
	"too-old": "The helper is too old (protocol 1): update the helper.",
	impostor: "That helper didn't prove it knows the secret, so the plugin won't use it.",
	"rate-limited": "Too many wrong secrets: the helper refuses this computer for a minute.",
};

/**
 * Keeps the client in step with the global settings, and answers the property inspector: the
 * connection status, and the helpers found on the network.
 */
export class ConnectionManager {
	private current: ConnectionSettings = {};
	private started = false;

	constructor(
		private readonly client: Pick<HelperClient, "start" | "restart" | "status" | "onStatus">,
		private readonly browse: () => Promise<string[]>,
		private readonly toInspector: (payload: { status?: Status; helpers?: string[] }) => void,
	) {
		client.onStatus((status) => toInspector({ status }));
	}

	get settings(): ConnectionSettings {
		return this.current;
	}

	/** Connects with the stored settings. */
	start(raw: unknown): void {
		this.current = normaliseConnection(raw);
		this.started = true;
		this.client.start();
	}

	/** New global settings: reconnect if where or how to connect changed. */
	apply(raw: unknown): void {
		const next = normaliseConnection(raw);
		if (JSON.stringify(next) === JSON.stringify(this.current)) return;
		this.current = next;
		if (this.started) this.client.restart();
	}

	/** A message from the inspector; it asks for the helpers when it opens. */
	async inspectorMessage(payload: unknown): Promise<void> {
		if ((payload as { request?: unknown } | null)?.request !== "helpers") return;
		this.toInspector({ status: this.client.status });
		this.toInspector({ helpers: await this.browse() });
	}
}

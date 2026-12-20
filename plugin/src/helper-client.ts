import { randomBytes } from "node:crypto";

import { clientMac, envelopeMac, macsEqual, secretKey, serverMac, sessionKey } from "./auth";
import {
	authMessage,
	envelopeMessage,
	type HelloAuth,
	parseEnvelope,
	parseHelperMessage,
	pressMessage,
} from "./protocol";

/** The subset of a WebSocket the client uses (the `ws` package in the plugin, fakes in tests). */
export interface Socket {
	readonly readyState: number;
	send(data: string): void;
	close(): void;
	on(event: "open", listener: () => void): this;
	on(event: "message", listener: (data: unknown) => void): this;
	on(event: "close", listener: () => void): this;
	on(event: "error", listener: (error: Error) => void): this;
}

export type SocketFactory = (url: string) => Socket;

/** Where to connect, looked up again before every attempt. */
export type Target = {
	url: string;
	/** The helper is on another computer, chosen in the settings: it must speak version 2. */
	remote: boolean;
	/** The secret's words, if the user entered them. */
	secret?: string;
};

/**
 * Why the client is or isn't connected, for the property inspector (docs/deck-protocol-v2.md §7).
 * - `needs-secret`, `wrong-secret`, `too-old` and `impostor` wait for new settings before retrying,
 *   so a wrong secret doesn't run into the helper's rate limit.
 */
export type Status =
	| "connecting"
	| "connected"
	| "not-found"
	| "unreachable"
	| "needs-secret"
	| "wrong-secret"
	| "too-old"
	| "impostor"
	| "rate-limited";

export type HelperClientOptions = {
	/** Finds the helper: a target, or "not-found" when its name doesn't resolve. */
	locate: () => Promise<Target | "not-found">;
	createSocket: SocketFactory;
	reconnectDelayMs?: number;
	setTimer?: (fn: () => void, ms: number) => unknown;
	clearTimer?: (handle: unknown) => void;
	/** Derives K; replaceable so tests skip the slow scrypt. */
	deriveKey?: (words: string, salt: Buffer) => Promise<Buffer>;
	randomNonce?: () => Buffer;
};

const OPEN = 1;
const NONCE_LENGTH = 32;
/** How long the helper refuses an address after too many failed handshakes (§7). */
const RATE_LIMIT_MS = 60_000;

/** One connection attempt and how far its handshake has got. */
type Link = {
	socket: Socket;
	target: Target;
	phase: "hello" | "welcome" | "ready";
	helperNonce?: Buffer;
	pluginNonce?: Buffer;
	key?: Buffer;
	/** Set once authenticated: messages are then signed envelopes. */
	session?: Buffer;
	sendSeq: number;
	receiveSeq: number;
};

/**
 * Keeps a connection to the helper app, caches the latest image per slot and reports changes.
 * Authenticates with the shared secret when the helper asks for it (protocol version 2), and
 * reconnects after the helper goes away.
 */
export class HelperClient {
	readonly images = new Map<number, string>();
	private link?: Link;
	private timer?: unknown;
	private stopped = true;
	private generation = 0;
	private currentStatus: Status = "connecting";
	private readonly keys = new Map<string, Promise<Buffer>>();
	private readonly imageListeners = new Set<(slot: number, image: string | undefined) => void>();
	private readonly statusListeners = new Set<(status: Status) => void>();
	private readonly reconnectDelayMs: number;
	private readonly setTimer: (fn: () => void, ms: number) => unknown;
	private readonly clearTimer: (handle: unknown) => void;
	private readonly deriveKey: (words: string, salt: Buffer) => Promise<Buffer>;
	private readonly randomNonce: () => Buffer;

	constructor(private readonly options: HelperClientOptions) {
		this.reconnectDelayMs = options.reconnectDelayMs ?? 2000;
		this.setTimer = options.setTimer ?? ((fn, ms) => setTimeout(fn, ms));
		this.clearTimer = options.clearTimer ?? ((h) => clearTimeout(h as ReturnType<typeof setTimeout>));
		this.deriveKey = options.deriveKey ?? secretKey;
		this.randomNonce = options.randomNonce ?? (() => randomBytes(NONCE_LENGTH));
	}

	get connected(): boolean {
		return this.link?.phase === "ready" && this.link.socket.readyState === OPEN;
	}

	get status(): Status {
		return this.currentStatus;
	}

	/** Listens for image changes. `image` is undefined when the helper disconnects. */
	onImage(listener: (slot: number, image: string | undefined) => void): () => void {
		this.imageListeners.add(listener);
		return () => this.imageListeners.delete(listener);
	}

	onStatus(listener: (status: Status) => void): () => void {
		this.statusListeners.add(listener);
		return () => this.statusListeners.delete(listener);
	}

	start(): void {
		this.stopped = false;
		void this.connect();
	}

	stop(): void {
		this.stopped = true;
		this.generation++;
		this.cancelTimer();
		this.drop();
	}

	/** The settings changed: drop the connection and connect again at once. */
	restart(): void {
		this.stop();
		this.start();
	}

	/** Reports a key press. Returns false when not connected. */
	press(slot: number): boolean {
		if (!this.connected) return false;
		this.send(this.link!, pressMessage(slot));
		return true;
	}

	private async connect(): Promise<void> {
		if (this.stopped) return;
		const generation = ++this.generation;
		this.setStatus("connecting");
		let target: Target | "not-found";
		try {
			target = await this.options.locate();
		} catch {
			target = "not-found";
		}
		if (generation !== this.generation) return;
		if (target === "not-found") {
			this.setStatus("not-found");
			this.scheduleReconnect();
			return;
		}
		let socket: Socket;
		try {
			socket = this.options.createSocket(target.url);
		} catch {
			this.setStatus("unreachable");
			this.scheduleReconnect();
			return;
		}
		const link: Link = { socket, target, phase: "hello", sendSeq: 0, receiveSeq: 0 };
		this.link = link;
		socket.on("message", (data) => void this.handle(link, String(data)));
		socket.on("close", () => this.closed(link));
		socket.on("error", () => {
			/* A close event follows. */
		});
	}

	private async handle(link: Link, text: string): Promise<void> {
		if (link !== this.link) return;
		if (link.session) {
			this.handleSigned(link, text);
			return;
		}
		const message = parseHelperMessage(text);
		if (!message) return;
		if (message.type === "error") {
			this.refused(link, message.code);
			return;
		}
		if (link.phase === "hello" && message.type === "hello") {
			await this.hello(link, message.version, message.auth);
		} else if (link.phase === "welcome" && message.type === "welcome") {
			this.welcome(link, message.mac);
		} else if (link.phase === "ready" && message.type === "slot") {
			this.showImage(message.slot, message.image);
		}
	}

	private async hello(link: Link, version: number, auth: HelloAuth): Promise<void> {
		if (auth.kind === "none") {
			// A helper on another computer that doesn't authenticate is version 1 (§8). Version 2
			// skips the handshake only when it sees this computer, as with "localhost" typed in.
			if (link.target.remote && version < 2) return this.giveUp(link, "too-old");
			link.phase = "ready";
			this.setStatus("connected");
			return;
		}
		const words = link.target.secret;
		if (!words) return this.giveUp(link, "needs-secret");
		const key = await this.key(words, auth.salt);
		if (link !== this.link) return;
		if (!key) return this.giveUp(link, "wrong-secret");
		link.key = key;
		link.helperNonce = auth.nonce;
		link.pluginNonce = this.randomNonce();
		link.phase = "welcome";
		link.socket.send(authMessage(link.pluginNonce, clientMac(key, auth.nonce, link.pluginNonce)));
	}

	private welcome(link: Link, mac: Buffer): void {
		const { key, helperNonce, pluginNonce } = link;
		if (!key || !helperNonce || !pluginNonce) return;
		// A helper that can't prove it knows the secret may be posing as the real one (§4).
		if (!macsEqual(mac, serverMac(key, helperNonce, pluginNonce))) return this.giveUp(link, "impostor");
		link.session = sessionKey(key, helperNonce, pluginNonce);
		link.phase = "ready";
		this.setStatus("connected");
	}

	/** An authenticated frame: check its MAC and sequence number before reading it (§5). */
	private handleSigned(link: Link, text: string): void {
		const envelope = parseEnvelope(text);
		const valid =
			envelope !== undefined &&
			envelope.seq === link.receiveSeq &&
			macsEqual(envelope.mac, envelopeMac(link.session!, "H", envelope.seq, envelope.msg));
		if (!valid) {
			// Tampering or replay: drop the connection and start a fresh one.
			link.socket.close();
			return;
		}
		link.receiveSeq++;
		const message = parseHelperMessage(envelope.msg);
		if (message?.type === "slot") this.showImage(message.slot, message.image);
	}

	private send(link: Link, msg: string): void {
		if (!link.session) {
			link.socket.send(msg);
			return;
		}
		const seq = link.sendSeq++;
		link.socket.send(envelopeMessage({ seq, msg, mac: envelopeMac(link.session, "P", seq, msg) }));
	}

	private refused(link: Link, code: string): void {
		if (code === "auth-failed") {
			this.giveUp(link, "wrong-secret");
		} else if (code === "rate-limited") {
			this.setStatus("rate-limited");
			this.drop();
			this.scheduleReconnect(RATE_LIMIT_MS);
		}
		// "timeout" and unknown codes: the close that follows reconnects as usual.
	}

	/** Stops until the settings change: retrying can't help, and wrong secrets count against us. */
	private giveUp(link: Link, status: Status): void {
		if (link !== this.link) return;
		this.generation++;
		this.cancelTimer();
		this.setStatus(status);
		this.drop();
	}

	private async key(words: string, salt: Buffer): Promise<Buffer | undefined> {
		const id = `${salt.toString("base64")} ${words}`;
		let key = this.keys.get(id);
		if (!key) {
			key = this.deriveKey(words, salt);
			this.keys.clear();
			this.keys.set(id, key);
		}
		try {
			return await key;
		} catch {
			this.keys.delete(id);
			return undefined;
		}
	}

	private showImage(slot: number, image: string): void {
		if (this.images.get(slot) === image) return;
		this.images.set(slot, image);
		for (const l of this.imageListeners) l(slot, image);
	}

	private closed(link: Link): void {
		if (link !== this.link) return;
		const wasReady = link.phase === "ready";
		this.drop();
		if (this.stopped || this.isWaiting()) return;
		this.setStatus(wasReady ? "connecting" : "unreachable");
		this.scheduleReconnect();
	}

	/** Whether the status asks for new settings, so a close shouldn't trigger a retry. */
	private isWaiting(): boolean {
		return ["needs-secret", "wrong-secret", "too-old", "impostor", "rate-limited"].includes(this.currentStatus);
	}

	/** Forgets the connection and clears every image. */
	private drop(): void {
		const link = this.link;
		this.link = undefined;
		link?.socket.close();
		const slots = [...this.images.keys()];
		this.images.clear();
		for (const slot of slots) for (const l of this.imageListeners) l(slot, undefined);
	}

	private setStatus(status: Status): void {
		if (status === this.currentStatus) return;
		this.currentStatus = status;
		for (const l of this.statusListeners) l(status);
	}

	private cancelTimer(): void {
		if (this.timer !== undefined) this.clearTimer(this.timer);
		this.timer = undefined;
	}

	private scheduleReconnect(delay = this.reconnectDelayMs): void {
		if (this.stopped || this.timer !== undefined) return;
		this.timer = this.setTimer(() => {
			this.timer = undefined;
			void this.connect();
		}, delay);
	}
}

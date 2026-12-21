import { describe, expect, it, vi } from "vitest";

import { ConnectionManager, hostURL, locate, normaliseConnection, STATUS_TEXT } from "../src/connection";
import type { Status } from "../src/helper-client";

describe("normaliseConnection", () => {
	it("keeps text fields, trimmed, and drops the rest", () => {
		expect(normaliseConnection({ host: " deck-pc ", secret: " words ", extra: 1 })).toEqual({
			host: "deck-pc",
			secret: "words",
		});
		expect(normaliseConnection({ host: "", secret: 5 })).toEqual({});
		expect(normaliseConnection(null)).toEqual({});
		expect(normaliseConnection("x")).toEqual({});
	});

	it("prefers a found helper over a typed address", () => {
		expect(normaliseConnection({ instance: "WoW Bars Helper on attic", host: "deck-pc" })).toEqual({
			instance: "WoW Bars Helper on attic",
		});
	});
});

describe("hostURL", () => {
	it("adds the helper's port unless one is given", () => {
		expect(hostURL("deck-pc")).toBe("ws://deck-pc:47811");
		expect(hostURL("192.0.2.4:5000")).toBe("ws://192.0.2.4:5000");
		expect(hostURL("fe80::1")).toBe("ws://[fe80::1]:47811");
		expect(hostURL("[fe80::1]")).toBe("ws://[fe80::1]:47811");
		expect(hostURL("[fe80::1]:5000")).toBe("ws://[fe80::1]:5000");
	});
});

describe("locate", () => {
	const resolve = vi.fn(async (name: string) => (name === "found" ? { host: "192.0.2.9", port: 47811 } : undefined));

	it("connects to this computer by default", async () => {
		expect(await locate({}, resolve)).toEqual({ url: "ws://127.0.0.1:47811", remote: false, secret: undefined });
	});

	it("looks a found helper up again each time", async () => {
		expect(await locate({ instance: "found", secret: "s" }, resolve)).toEqual({
			url: "ws://192.0.2.9:47811",
			remote: true,
			secret: "s",
		});
		expect(await locate({ instance: "gone" }, resolve)).toBe("not-found");
	});

	it("connects to a typed address", async () => {
		expect(await locate({ host: "deck-pc", secret: "s" }, resolve)).toEqual({
			url: "ws://deck-pc:47811",
			remote: true,
			secret: "s",
		});
	});

	it("has a message for every status", () => {
		const statuses: Status[] = [
			"connecting",
			"connected",
			"not-found",
			"unreachable",
			"needs-secret",
			"wrong-secret",
			"too-old",
			"impostor",
			"rate-limited",
		];
		for (const s of statuses) expect(STATUS_TEXT[s]).toBeTruthy();
	});
});

describe("ConnectionManager", () => {
	function setup() {
		let listener: ((s: Status) => void) | undefined;
		const client = {
			start: vi.fn(),
			restart: vi.fn(),
			status: "connecting" as Status,
			onStatus: (l: (s: Status) => void) => {
				listener = l;
				return () => {};
			},
		};
		const sent: unknown[] = [];
		const manager = new ConnectionManager(client, async () => ["WoW Bars Helper on attic"], (p) => sent.push(p));
		return { client, sent, manager, emit: (s: Status) => listener!(s) };
	}

	it("starts with the stored settings and reconnects only when they change", () => {
		const { client, manager } = setup();
		manager.apply({ host: "early" });
		expect(client.restart).not.toHaveBeenCalled();
		manager.start({ host: "deck-pc" });
		expect(manager.settings).toEqual({ host: "deck-pc" });
		expect(client.start).toHaveBeenCalledOnce();
		manager.apply({ host: "deck-pc" });
		expect(client.restart).not.toHaveBeenCalled();
		manager.apply({ host: "deck-pc", secret: "words" });
		expect(client.restart).toHaveBeenCalledOnce();
	});

	it("tells the inspector the status and the helpers it finds", async () => {
		const { sent, manager, emit } = setup();
		emit("connected");
		await manager.inspectorMessage({ request: "helpers" });
		await manager.inspectorMessage({ request: "other" });
		await manager.inspectorMessage(null);
		expect(sent).toEqual([{ status: "connected" }, { status: "connecting" }, { helpers: ["WoW Bars Helper on attic"] }]);
	});
});

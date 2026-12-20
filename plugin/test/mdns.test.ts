import { type Answer, decode, encode } from "dns-packet";
import { describe, expect, it } from "vitest";

import { browse, instanceName, type MdnsOptions, queryPacket, records, resolve, SERVICE, type UdpSocket } from "../src/mdns";

const INSTANCE = "WoW Bars Helper on deck-pc";
const FULL = `${INSTANCE}.${SERVICE}`;

function response(answers: Answer[], additionals: Answer[] = []): Buffer {
	return encode({ type: "response", id: 0, flags: 1 << 10, answers, additionals });
}

/** A UDP socket that answers each query from a table of responses. */
class FakeUdp implements UdpSocket {
	sent: { packet: Buffer; port: number; address: string; via?: string }[] = [];
	closed = false;
	via?: string;
	private onMessage?: (message: Buffer) => void;

	constructor(
		private readonly answer: (question: string, via?: string) => Buffer[],
		private readonly failSend = false,
	) {}

	on(event: string, listener: (arg: never) => void): this {
		if (event === "message") this.onMessage = listener as (m: Buffer) => void;
		return this;
	}

	bind(_port: number, callback: () => void): void {
		callback();
	}

	setMulticastInterface(address: string): void {
		if (address === "bad") throw new Error("EADDRNOTAVAIL");
		this.via = address;
	}

	send(packet: Buffer, port: number, address: string, callback: (error: Error | null) => void): void {
		this.sent.push({ packet, port, address, via: this.via });
		if (this.failSend) return callback(new Error("EHOSTUNREACH"));
		callback(null);
		const question = decode(packet).questions![0]!.name;
		for (const reply of this.answer(question, this.via)) this.onMessage?.(reply);
	}

	close(): void {
		this.closed = true;
	}
}

function options(answer: (question: string, via?: string) => Buffer[], interfaces = ["192.0.2.2"]) {
	const sockets: FakeUdp[] = [];
	const opts: MdnsOptions = {
		createSocket: () => {
			const s = new FakeUdp(answer);
			sockets.push(s);
			return s;
		},
		interfaces: () => interfaces,
		setTimer: (fn) => {
			fn();
			return undefined;
		},
	};
	return { opts, sockets };
}

describe("queryPacket", () => {
	it("asks for unicast replies in every question", () => {
		const packet = queryPacket(SERVICE, ["SRV", "TXT"]);
		const decoded = decode(packet);
		expect(decoded.questions!.map((q) => [q.name, q.type])).toEqual([
			[SERVICE, "SRV"],
			[SERVICE, "TXT"],
		]);
		// dns-packet decodes the class with the QU bit as an unknown class 0x8001.
		expect(decoded.questions!.map((q) => q.class)).toEqual(["UNKNOWN_32769", "UNKNOWN_32769"]);
	});
});

describe("records", () => {
	it("reads answers and additional records of responses only", () => {
		const ptr: Answer = { type: "PTR", name: SERVICE, data: FULL };
		const a: Answer = { type: "A", name: "deck-pc.local", data: "192.0.2.9" };
		expect(records(response([ptr], [a])).map((r) => r.type)).toEqual(["PTR", "A"]);
		expect(records(queryPacket(SERVICE, ["PTR"]))).toEqual([]);
		expect(records(Buffer.from("junk"))).toEqual([]);
	});

	it("names instances by their service record name", () => {
		expect(instanceName(FULL)).toBe(INSTANCE);
		expect(instanceName(`${INSTANCE}._WOWBARS._TCP.LOCAL`)).toBe(INSTANCE);
		expect(instanceName("printer._ipp._tcp.local")).toBeUndefined();
	});
});

describe("browse", () => {
	it("lists each helper once, sorted, from every interface", async () => {
		const other = `WoW Bars Helper on attic.${SERVICE}`;
		const { opts, sockets } = options(
			() => [
				response([
					{ type: "PTR", name: SERVICE, data: FULL },
					{ type: "PTR", name: SERVICE, data: other },
					{ type: "PTR", name: "_ipp._tcp.local", data: "printer._ipp._tcp.local" },
				]),
			],
			["192.0.2.2", "198.51.100.2"],
		);
		expect(await browse(opts)).toEqual(["WoW Bars Helper on attic", INSTANCE]);
		// One socket per interface, each sending to the mDNS group and closed afterwards.
		expect(sockets.map((s) => s.sent.map((x) => [x.via, x.address, x.port]))).toEqual([
			[["192.0.2.2", "224.0.0.251", 5353]],
			[["198.51.100.2", "224.0.0.251", 5353]],
		]);
		expect(sockets.every((s) => s.closed)).toBe(true);
	});

	it("carries on past interfaces that can't send, or sockets that can't open", async () => {
		const { opts } = options(() => [response([{ type: "PTR", name: SERVICE, data: FULL }])], ["bad", "192.0.2.2"]);
		expect(await browse(opts)).toEqual([INSTANCE]);

		let created = 0;
		const failing: MdnsOptions = {
			...opts,
			createSocket: () => {
				if (created++ === 0) throw new Error("EMFILE");
				return new FakeUdp(() => [], true);
			},
			interfaces: () => ["192.0.2.2", "198.51.100.2"],
		};
		expect(await browse(failing)).toEqual([]);
	});
});

describe("resolve", () => {
	const srv: Answer = { type: "SRV", name: FULL, data: { target: "deck-pc.local", port: 47811 } };

	it("uses the address sent along with the service record", async () => {
		const { opts } = options(() => [response([srv], [{ type: "A", name: "deck-pc.local", data: "192.0.2.9" }])]);
		expect(await resolve(opts, INSTANCE)).toEqual({ host: "192.0.2.9", port: 47811 });
	});

	it("asks for the address when it isn't sent along", async () => {
		const { opts } = options((question) =>
			question === "deck-pc.local"
				? [response([{ type: "A", name: "deck-pc.local", data: "192.0.2.10" }])]
				: [response([srv])],
		);
		expect(await resolve(opts, INSTANCE)).toEqual({ host: "192.0.2.10", port: 47811 });
	});

	it("falls back to the host name, and reports a helper that doesn't answer", async () => {
		const { opts } = options((question) => (question === "deck-pc.local" ? [] : [response([srv])]));
		expect(await resolve(opts, INSTANCE)).toEqual({ host: "deck-pc.local", port: 47811 });
		expect(await resolve(options(() => []).opts, INSTANCE)).toBeUndefined();
	});
});

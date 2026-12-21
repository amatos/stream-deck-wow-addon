import { decode, encode, type Answer, type Packet } from "dns-packet";

/**
 * Finds helpers on the local network over mDNS / DNS-SD (docs/deck-protocol-v2.md §2).
 *
 * Queries go out from a random UDP port, not 5353. mDNS responders answer such one-shot
 * queries by unicast straight back to that port (RFC 6762 §6.7), so the plugin never listens
 * on 5353 and Windows Firewall needs no rule for it. The questions also set the QU bit, which
 * asks for unicast replies from responders that only honour that.
 */

export const SERVICE = "_wowbars._tcp.local";
const MDNS_ADDRESS = "224.0.0.251";
const MDNS_PORT = 5353;
/** The "unicast response requested" bit in a question's class (RFC 6762 §5.4). */
const QU = 0x8000;
const CLASS_IN = 1;

/** The subset of a Node dgram socket the queries use (fakes in tests). */
export interface UdpSocket {
	on(event: "message", listener: (message: Buffer) => void): this;
	on(event: "error", listener: (error: Error) => void): this;
	bind(port: number, callback: () => void): void;
	setMulticastInterface(address: string): void;
	send(message: Buffer, port: number, address: string, callback: (error: Error | null) => void): void;
	close(): void;
}

export type MdnsOptions = {
	createSocket: () => UdpSocket;
	/** The IPv4 addresses of this computer's network interfaces, to send the query on each. */
	interfaces: () => string[];
	/** How long to collect answers, in milliseconds. */
	timeoutMs?: number;
	setTimer?: (fn: () => void, ms: number) => unknown;
};

/** Where a helper listens. */
export type Location = { host: string; port: number };

/** A query packet for `name`, with the QU bit set on every question. */
export function queryPacket(name: string, types: ("PTR" | "SRV" | "TXT" | "A")[], id = 0): Buffer {
	const packet = encode({ type: "query", id, flags: 0, questions: types.map((type) => ({ type, name, class: "IN" })) });
	// dns-packet can't encode the QU bit, so set it in each question's class field.
	let offset = 12;
	for (let i = 0; i < types.length; i++) {
		offset = skipName(packet, offset);
		packet.writeUInt16BE(CLASS_IN | QU, offset + 2);
		offset += 4;
	}
	return packet;
}

/** The offset just past the (uncompressed) name at `offset`. */
function skipName(packet: Buffer, offset: number): number {
	while (packet[offset] !== 0) offset += packet[offset]! + 1;
	return offset + 1;
}

/** Every answer and additional record of a response, or none for anything else. */
export function records(message: Buffer): Answer[] {
	let packet: Packet;
	try {
		packet = decode(message);
	} catch {
		return [];
	}
	if (packet.type !== "response") return [];
	return [...(packet.answers ?? []), ...(packet.additionals ?? [])];
}

/** The instance name of a service record name: "WoW Bars Helper on deck-pc._wowbars._tcp.local" → "WoW Bars Helper on deck-pc". */
export function instanceName(name: string): string | undefined {
	const suffix = `.${SERVICE}`;
	if (name.toLowerCase().endsWith(suffix.toLowerCase())) return name.slice(0, -suffix.length);
	return undefined;
}

/**
 * Sends a query on every interface and collects the records that come back until the timeout.
 * Each interface gets a socket of its own: on macOS, pointing a socket's multicast at an
 * interface that can't reach the network (a VPN, say) also loses the replies to its earlier
 * queries.
 */
export function query(options: MdnsOptions, name: string, types: ("PTR" | "SRV" | "TXT" | "A")[]): Promise<Answer[]> {
	const setTimer = options.setTimer ?? ((fn, ms) => setTimeout(fn, ms));
	const packet = queryPacket(name, types);
	return new Promise((resolve) => {
		const found: Answer[] = [];
		const sockets: UdpSocket[] = [];
		for (const address of options.interfaces()) {
			let socket: UdpSocket;
			try {
				socket = options.createSocket();
			} catch {
				continue;
			}
			sockets.push(socket);
			socket.on("message", (message) => found.push(...records(message)));
			// An interface that can't send multicast fails on its own; the others carry on.
			socket.on("error", () => {});
			socket.bind(0, () => {
				try {
					socket.setMulticastInterface(address);
					socket.send(packet, MDNS_PORT, MDNS_ADDRESS, () => {});
				} catch {
					/* this interface can't send multicast */
				}
			});
		}
		setTimer(() => {
			for (const socket of sockets) {
				try {
					socket.close();
				} catch {
					/* already closed */
				}
			}
			resolve(found);
		}, options.timeoutMs ?? 1500);
	});
}

/** The instance names of the helpers on the network, sorted. */
export async function browse(options: MdnsOptions): Promise<string[]> {
	const answers = await query(options, SERVICE, ["PTR"]);
	const names = new Set<string>();
	for (const a of answers) {
		if (a.type !== "PTR" || a.name.toLowerCase() !== SERVICE.toLowerCase()) continue;
		const instance = instanceName(a.data);
		if (instance) names.add(instance);
	}
	return [...names].sort((a, b) => a.localeCompare(b));
}

/**
 * Where the helper with this instance name listens: its address and port, looked up afresh so a
 * new address from DHCP doesn't matter. Undefined if no helper by that name answers.
 */
export async function resolve(options: MdnsOptions, instance: string): Promise<Location | undefined> {
	const name = `${instance}.${SERVICE}`;
	const answers = await query(options, name, ["SRV", "TXT"]);
	const srv = answers.find((a) => a.type === "SRV" && a.name.toLowerCase() === name.toLowerCase());
	if (srv?.type !== "SRV") return undefined;
	const target = srv.data.target;
	const address = (list: Answer[]) => {
		const a = list.find((r) => r.type === "A" && r.name.toLowerCase() === target.toLowerCase());
		return a?.type === "A" ? a.data : undefined;
	};
	// Responders often send the address along; if not, ask for it.
	const ip = address(answers) ?? address(await query(options, target, ["A"]));
	return { host: ip ?? target, port: srv.data.port };
}

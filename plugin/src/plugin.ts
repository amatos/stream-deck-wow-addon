import { createSocket as createUdpSocket } from "node:dgram";
import { networkInterfaces } from "node:os";

import streamDeck from "@elgato/streamdeck";
import WebSocket from "ws";

import { SlotAction } from "./actions/slot";
import { ConnectionManager, locate } from "./connection";
import { HelperClient, type Socket } from "./helper-client";
import { browse, type MdnsOptions, resolve, type UdpSocket } from "./mdns";
import { SlotController } from "./slot-controller";

streamDeck.logger.setLevel("info");

const mdns: MdnsOptions = {
	createSocket: () => createUdpSocket({ type: "udp4" }) as unknown as UdpSocket,
	interfaces: () =>
		Object.values(networkInterfaces())
			.flat()
			.filter((i) => i !== undefined && i.family === "IPv4" && !i.internal)
			.map((i) => i!.address),
};

const client: HelperClient = new HelperClient({
	locate: () => locate(connection.settings, (instance) => resolve(mdns, instance)),
	createSocket: (url) => new WebSocket(url) as unknown as Socket,
});
const connection: ConnectionManager = new ConnectionManager(
	client,
	() => browse(mdns),
	(payload) => void streamDeck.ui.sendToPropertyInspector(payload),
);
const controller = new SlotController(client);

streamDeck.actions.registerAction(new SlotAction(controller, (payload) => void connection.inspectorMessage(payload)));
streamDeck.settings.onDidReceiveGlobalSettings((ev) => connection.apply(ev.settings));
await streamDeck.connect();
connection.start(await streamDeck.settings.getGlobalSettings());

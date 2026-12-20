/**
 * Property inspector for the WoW Slot action, built into ui/inspector.js.
 * Each bar lists only the buttons it has, and changing bars drops a button the new bar does not have.
 */
import { type ConnectionSettings, normaliseConnection, STATUS_TEXT } from "./connection";
import type { Status } from "./helper-client";
import { BAR_BUTTONS, buttonsFor, type NormalisedSettings, normaliseSettings, type SlotSettings } from "./slots";

/** The bits of a <select> the inspector uses. */
export interface SelectLike {
	value: string;
	innerHTML: string;
	addEventListener(type: "change", listener: () => void): void;
}

export function barOptionsHTML(): string {
	const labels = ["Bar 1 (main)", "Bar 2", "Bar 3", "Bar 4", "Bar 5"];
	return (
		`<option value="">Choose a bar</option>` +
		BAR_BUTTONS.map((_, i) => `<option value="${i + 1}">${labels[i]}</option>`).join("")
	);
}

export function buttonOptionsHTML(bar: string | undefined): string {
	const n = buttonsFor(bar);
	let html = `<option value="">${n ? "Choose a button" : "Choose a bar first"}</option>`;
	for (let b = 1; b <= n; b++) html += `<option value="${b}">${b}</option>`;
	return html;
}

/** Wires two selects to settings; `save` persists them. Returns a function to apply incoming settings. */
export function bindInspector(
	barSelect: SelectLike,
	buttonSelect: SelectLike,
	save: (settings: SlotSettings) => void,
): (settings: SlotSettings) => void {
	let current: NormalisedSettings = {};

	const show = (settings: SlotSettings) => {
		current = normaliseSettings(settings);
		barSelect.innerHTML = barOptionsHTML();
		barSelect.value = current.bar ?? "";
		buttonSelect.innerHTML = buttonOptionsHTML(current.bar);
		buttonSelect.value = current.button ?? "";
	};

	barSelect.addEventListener("change", () => {
		show({ bar: barSelect.value || undefined, button: current.button });
		save(current);
	});
	buttonSelect.addEventListener("change", () => {
		current = normaliseSettings({ bar: current.bar, button: buttonSelect.value || undefined });
		buttonSelect.value = current.button ?? "";
		save(current);
	});

	show({});
	return show;
}

/** The bits of an <input> the inspector uses. */
export interface InputLike {
	value: string;
	addEventListener(type: "change", listener: () => void): void;
}

/** An element the inspector shows, hides or writes text into. */
export interface ElementLike {
	hidden: boolean;
	textContent: string | null;
}

export type ConnectionElements = {
	helper: SelectLike;
	host: InputLike;
	hostRow: ElementLike;
	secret: InputLike;
	secretRow: ElementLike;
	status: ElementLike;
};

/** The helper select's value for "another computer, by name or address". */
const BY_ADDRESS = "address";
const FOUND = "found:";

function escapeHTML(text: string): string {
	return text.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

/** The helper select's options: this computer, the helpers found, and one typed by address. */
export function helperOptionsHTML(found: string[], chosen?: string): string {
	const names = chosen && !found.includes(chosen) ? [...found, chosen] : found;
	return (
		`<option value="">This computer</option>` +
		names
			.map((name) => {
				const label = found.includes(name) ? name : `${name} (not found)`;
				return `<option value="${escapeHTML(FOUND + name)}">${escapeHTML(label)}</option>`;
			})
			.join("") +
		`<option value="${BY_ADDRESS}">Another computer, by name or address</option>`
	);
}

/**
 * Wires the connection fields to the plugin's global settings (docs/deck-protocol-v2.md §2):
 * which helper, its address if typed, and the secret. Returns functions that show incoming
 * settings, the helpers found on the network and the connection status.
 */
export function bindConnection(
	els: ConnectionElements,
	save: (settings: ConnectionSettings) => void,
): { showSettings(raw: unknown): void; showHelpers(names: string[]): void; showStatus(status: Status): void } {
	let current: ConnectionSettings = {};
	let found: string[] = [];
	let byAddress = false;

	const render = () => {
		els.helper.innerHTML = helperOptionsHTML(found, current.instance);
		els.helper.value = current.instance ? FOUND + current.instance : byAddress || current.host ? BY_ADDRESS : "";
		els.host.value = current.host ?? "";
		els.secret.value = current.secret ?? "";
		const local = els.helper.value === "";
		els.hostRow.hidden = els.helper.value !== BY_ADDRESS;
		els.secretRow.hidden = local;
	};
	const update = (next: ConnectionSettings) => {
		current = normaliseConnection(next);
		render();
		save(current);
	};

	els.helper.addEventListener("change", () => {
		const value = els.helper.value;
		byAddress = value === BY_ADDRESS;
		const instance = value.startsWith(FOUND) ? value.slice(FOUND.length) : undefined;
		update({ instance, host: byAddress ? current.host : undefined, secret: current.secret });
	});
	els.host.addEventListener("change", () => update({ host: els.host.value, secret: current.secret }));
	els.secret.addEventListener("change", () => update({ ...current, secret: els.secret.value }));

	render();
	return {
		showSettings(raw) {
			current = normaliseConnection(raw);
			byAddress = current.host !== undefined;
			render();
		},
		showHelpers(names) {
			found = names;
			render();
		},
		showStatus(status) {
			els.status.textContent = STATUS_TEXT[status] ?? "";
		},
	};
}

const ACTION = "cc.matos.streamdeck.wowbars.slot";

type InspectorGlobals = {
	document: { getElementById(id: string): unknown };
	WebSocket: new (url: string) => {
		onopen: (() => void) | null;
		onmessage: ((ev: { data: string }) => void) | null;
		send(data: string): void;
	};
};

/**
 * Stream Deck calls window.connectElgatoStreamDeckSocket when the inspector opens.
 * Registers with Stream Deck, shows the key's settings and saves changes.
 */
export function connect(
	g: InspectorGlobals,
	port: string,
	uuid: string,
	registerEvent: string,
	_info: string,
	actionInfo: string,
): void {
	const ws = new g.WebSocket(`ws://127.0.0.1:${port}`);
	const send = (message: object) => ws.send(JSON.stringify(message));
	const save = (settings: SlotSettings) => send({ event: "setSettings", context: uuid, payload: settings });
	const el = (id: string) => g.document.getElementById(id);
	const connection = bindConnection(
		{
			helper: el("helper") as SelectLike,
			host: el("host") as InputLike,
			hostRow: el("host-row") as ElementLike,
			secret: el("secret") as InputLike,
			secretRow: el("secret-row") as ElementLike,
			status: el("status") as ElementLike,
		},
		(settings) => send({ event: "setGlobalSettings", context: uuid, payload: settings }),
	);
	const apply = bindInspector(
		g.document.getElementById("bar") as SelectLike,
		g.document.getElementById("button") as SelectLike,
		save,
	);
	try {
		apply((JSON.parse(actionInfo) as { payload?: { settings?: SlotSettings } }).payload?.settings ?? {});
	} catch {
		apply({});
	}
	ws.onopen = () => {
		send({ event: registerEvent, uuid });
		send({ event: "getGlobalSettings", context: uuid });
		// Ask the plugin to look for helpers and report its status.
		send({ event: "sendToPlugin", context: uuid, action: ACTION, payload: { request: "helpers" } });
	};
	ws.onmessage = (ev) => {
		try {
			const m = JSON.parse(ev.data) as {
				event?: string;
				payload?: { settings?: unknown; helpers?: unknown; status?: unknown };
			};
			if (m.event === "didReceiveSettings") apply((m.payload?.settings as SlotSettings) ?? {});
			if (m.event === "didReceiveGlobalSettings") connection.showSettings(m.payload?.settings);
			if (m.event === "sendToPropertyInspector") {
				const { helpers, status } = m.payload ?? {};
				if (Array.isArray(helpers)) connection.showHelpers(helpers.filter((h): h is string => typeof h === "string"));
				if (typeof status === "string" && status in STATUS_TEXT) connection.showStatus(status as Status);
			}
		} catch {
			/* ignore malformed messages */
		}
	};
}

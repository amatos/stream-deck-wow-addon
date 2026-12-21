import { describe, expect, it, vi } from "vitest";

import {
	barOptionsHTML,
	bindConnection,
	bindInspector,
	buttonOptionsHTML,
	connect,
	type ElementLike,
	helperOptionsHTML,
	type InputLike,
	type SelectLike,
} from "../src/inspector";
import { normaliseSettings } from "../src/slots";

class FakeSelect implements SelectLike {
	value = "";
	innerHTML = "";
	private listener?: () => void;
	addEventListener(_type: "change", listener: () => void): void {
		this.listener = listener;
	}
	choose(value: string): void {
		this.value = value;
		this.listener?.();
	}
	get options(): string[] {
		return [...this.innerHTML.matchAll(/value="([^"]*)"/g)].map((m) => m[1]!);
	}
}

class FakeInput implements InputLike {
	value = "";
	private listener?: () => void;
	addEventListener(_type: "change", listener: () => void): void {
		this.listener = listener;
	}
	type(value: string): void {
		this.value = value;
		this.listener?.();
	}
}

class FakeElement implements ElementLike {
	hidden = false;
	textContent: string | null = null;
}

function connectionElements() {
	return {
		helper: new FakeSelect(),
		host: new FakeInput(),
		hostRow: new FakeElement(),
		secret: new FakeInput(),
		secretRow: new FakeElement(),
		status: new FakeElement(),
	};
}

describe("normaliseSettings", () => {
	it("keeps valid settings as strings", () => {
		expect(normaliseSettings({ bar: 2, button: 12 })).toEqual({ bar: "2", button: "12" });
		expect(normaliseSettings({ bar: "4", button: "12" })).toEqual({ bar: "4", button: "12" });
	});

	it("drops a button the bar does not have", () => {
		expect(normaliseSettings({ bar: "4", button: "13" })).toEqual({ bar: "4" });
		expect(normaliseSettings({ bar: "1", button: "0" })).toEqual({ bar: "1" });
	});

	it("drops an unknown bar and its button", () => {
		expect(normaliseSettings({ bar: "7", button: "1" })).toEqual({});
		expect(normaliseSettings({ bar: "5", button: "12" })).toEqual({ bar: "5", button: "12" });
		expect(normaliseSettings({ button: "1" })).toEqual({});
	});
});

describe("inspector options", () => {
	it("lists five bars", () => {
		expect(barOptionsHTML()).toContain('value="5">Bar 5');
		expect(barOptionsHTML()).not.toContain('value="6"');
	});

	it("lists 12 buttons for every bar", () => {
		const count = (html: string) => (html.match(/value="\d+"/g) ?? []).length;
		expect(count(buttonOptionsHTML("1"))).toBe(12);
		expect(count(buttonOptionsHTML("4"))).toBe(12);
		expect(count(buttonOptionsHTML(undefined))).toBe(0);
		expect(buttonOptionsHTML(undefined)).toContain("Choose a bar first");
	});
});

describe("bindInspector", () => {
	function setup() {
		const bar = new FakeSelect();
		const button = new FakeSelect();
		const save = vi.fn();
		const apply = bindInspector(bar, button, save);
		return { bar, button, save, apply };
	}

	it("starts empty", () => {
		const { bar, button } = setup();
		expect(bar.value).toBe("");
		expect(button.options).toEqual([""]);
	});

	it("shows stored settings", () => {
		const { bar, button, apply } = setup();
		apply({ bar: "2", button: "11" });
		expect(bar.value).toBe("2");
		expect(button.value).toBe("11");
		expect(button.options).toHaveLength(13);
	});

	it("offers all 12 buttons on bar 4", () => {
		const { button, apply } = setup();
		apply({ bar: "4", button: "12" });
		expect(button.value).toBe("12");
		expect(button.options).toHaveLength(13);
	});

	it("drops a stored button that does not exist", () => {
		const { button, apply } = setup();
		apply({ bar: "4", button: "13" });
		expect(button.value).toBe("");
	});

	it("keeps the button when switching bars", () => {
		const { bar, save, apply } = setup();
		apply({ bar: "2", button: "12" });
		bar.choose("4");
		expect(save).toHaveBeenLastCalledWith({ bar: "4", button: "12" });
	});

	it("saves a chosen button", () => {
		const { bar, button, save } = setup();
		bar.choose("3");
		button.choose("9");
		expect(save).toHaveBeenLastCalledWith({ bar: "3", button: "9" });
	});

	it("rejects a button outside the bar if one is forced in", () => {
		const { bar, button, save } = setup();
		bar.choose("4");
		button.choose("13");
		expect(save).toHaveBeenLastCalledWith({ bar: "4" });
		expect(button.value).toBe("");
	});

	it("clears the button when no bar is chosen", () => {
		const { bar, button, save, apply } = setup();
		apply({ bar: "1", button: "3" });
		bar.choose("");
		expect(save).toHaveBeenLastCalledWith({});
		expect(button.options).toEqual([""]);
	});

	it("can clear the bar", () => {
		const { bar, save, apply } = setup();
		apply({ bar: "1", button: "1" });
		bar.choose("");
		expect(save).toHaveBeenLastCalledWith({});
	});
});

describe("helper options", () => {
	it("lists this computer, the helpers found and a typed address, escaping names", () => {
		const html = helperOptionsHTML(["A <b>"], "Gone");
		expect(html).toContain('<option value="">This computer</option>');
		expect(html).toContain("A &#60;b&#62;");
		expect(html).toContain("Gone (not found)");
		expect(html).toContain('value="address"');
	});
});

describe("bindConnection", () => {
	function setup() {
		const els = connectionElements();
		const save = vi.fn();
		const ui = bindConnection(els, save);
		return { els, save, ui };
	}

	it("starts on this computer, with no address or secret to fill in", () => {
		const { els } = setup();
		expect(els.helper.value).toBe("");
		expect(els.hostRow.hidden).toBe(true);
		expect(els.secretRow.hidden).toBe(true);
	});

	it("chooses a found helper and asks for its secret", () => {
		const { els, save, ui } = setup();
		ui.showHelpers(["WoW Bars Helper on attic"]);
		els.helper.choose("found:WoW Bars Helper on attic");
		expect(save).toHaveBeenLastCalledWith({ instance: "WoW Bars Helper on attic" });
		expect(els.secretRow.hidden).toBe(false);
		expect(els.hostRow.hidden).toBe(true);
		els.secret.type(" Abacus bagel ");
		expect(save).toHaveBeenLastCalledWith({ instance: "WoW Bars Helper on attic", secret: "Abacus bagel" });
	});

	it("takes a typed address", () => {
		const { els, save } = setup();
		els.helper.choose("address");
		expect(els.hostRow.hidden).toBe(false);
		expect(save).toHaveBeenLastCalledWith({});
		els.host.type("deck-pc");
		expect(save).toHaveBeenLastCalledWith({ host: "deck-pc" });
		els.helper.choose("");
		expect(save).toHaveBeenLastCalledWith({});
		expect(els.hostRow.hidden).toBe(true);
	});

	it("shows stored settings, including a helper that isn't found now", () => {
		const { els, ui } = setup();
		ui.showSettings({ instance: "WoW Bars Helper on attic", secret: "words" });
		expect(els.helper.value).toBe("found:WoW Bars Helper on attic");
		expect(els.helper.innerHTML).toContain("(not found)");
		expect(els.secret.value).toBe("words");
		ui.showSettings({ host: "deck-pc" });
		expect(els.helper.value).toBe("address");
		expect(els.host.value).toBe("deck-pc");
	});

	it("shows the status", () => {
		const { els, ui } = setup();
		ui.showStatus("wrong-secret");
		expect(els.status.textContent).toContain("Wrong secret");
	});
});

describe("connect", () => {
	class FakeWS {
		static last?: FakeWS;
		sent: unknown[] = [];
		onopen: (() => void) | null = null;
		onmessage: ((ev: { data: string }) => void) | null = null;
		constructor(readonly url: string) {
			FakeWS.last = this;
		}
		send(data: string): void {
			this.sent.push(JSON.parse(data));
		}
	}

	function globals() {
		const c = connectionElements();
		const els = { bar: new FakeSelect(), button: new FakeSelect() };
		const all: Record<string, unknown> = {
			...els,
			helper: c.helper,
			host: c.host,
			"host-row": c.hostRow,
			secret: c.secret,
			"secret-row": c.secretRow,
			status: c.status,
		};
		return { els, c, g: { document: { getElementById: (id: string) => all[id] }, WebSocket: FakeWS } };
	}

	it("loads the global settings, asks the plugin for helpers and saves the connection", () => {
		const { c, g } = globals();
		connect(g, "1", "CTX", "reg", "{}", "{}");
		const ws = FakeWS.last!;
		ws.onopen!();
		expect(ws.sent.slice(1)).toEqual([
			{ event: "getGlobalSettings", context: "CTX" },
			{
				event: "sendToPlugin",
				context: "CTX",
				action: "cc.matos.streamdeck.wowbars.slot",
				payload: { request: "helpers" },
			},
		]);
		ws.onmessage!({ data: JSON.stringify({ event: "didReceiveGlobalSettings", payload: { settings: { host: "deck-pc" } } }) });
		expect(c.host.value).toBe("deck-pc");
		ws.onmessage!({
			data: JSON.stringify({ event: "sendToPropertyInspector", payload: { helpers: ["attic", 5], status: "connected" } }),
		});
		expect(c.helper.options).toContain("found:attic");
		expect(c.status.textContent).toBe("Connected");
		ws.onmessage!({ data: JSON.stringify({ event: "sendToPropertyInspector", payload: { status: "bogus" } }) });
		expect(c.status.textContent).toBe("Connected");
		c.secret.type("words");
		expect(ws.sent.at(-1)).toEqual({ event: "setGlobalSettings", context: "CTX", payload: { host: "deck-pc", secret: "words" } });
	});

	it("registers, shows settings and saves changes", () => {
		const { els, g } = globals();
		connect(g, "28196", "CTX", "registerPropertyInspector", "{}", JSON.stringify({ payload: { settings: { bar: "2", button: "3" } } }));
		const ws = FakeWS.last!;
		expect(ws.url).toBe("ws://127.0.0.1:28196");
		expect(els.bar!.value).toBe("2");
		ws.onopen!();
		expect(ws.sent[0]).toEqual({ event: "registerPropertyInspector", uuid: "CTX" });
		els.button!.choose("7");
		expect(ws.sent.at(-1)).toEqual({ event: "setSettings", context: "CTX", payload: { bar: "2", button: "7" } });
	});

	it("follows settings pushed by Stream Deck and ignores junk", () => {
		const { els, g } = globals();
		connect(g, "1", "CTX", "reg", "{}", "not json");
		const ws = FakeWS.last!;
		ws.onmessage!({ data: JSON.stringify({ event: "didReceiveSettings", payload: { settings: { bar: "4", button: "11" } } }) });
		expect(els.bar!.value).toBe("4");
		expect(els.button!.value).toBe("11");
		ws.onmessage!({ data: "garbage" });
		ws.onmessage!({ data: JSON.stringify({ event: "other" }) });
		ws.onmessage!({ data: JSON.stringify({ event: "didReceiveSettings" }) });
		expect(els.bar!.value).toBe("");
	});
});

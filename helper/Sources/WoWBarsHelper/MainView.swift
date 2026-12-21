import AppKit
import DeckKit
import DeckLink
import StripKit
import SwiftUI

struct MainView: View {
    @ObservedObject var model: Model
    @State private var confirmingNewSecret = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            permissions
            game
            network
            slots
            settings
        }
        .padding(18)
        .frame(minWidth: 760)
    }

    // MARK: Sections

    private var permissions: some View {
        GroupBox("Permissions") {
            VStack(alignment: .leading, spacing: 8) {
                permissionRow(
                    "Screen Recording", granted: model.screenRecording,
                    detail: "Needed to read the strip from the WoW window.",
                    action: Permissions.requestScreenRecording
                )
                permissionRow(
                    "Accessibility", granted: model.accessibility,
                    detail: "Needed to send key presses to WoW.",
                    action: Permissions.requestAccessibility
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private func permissionRow(_ name: String, granted: Bool, detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            StatusDot(ok: granted)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Grant…", action: action) }
        }
    }

    private var game: some View {
        GroupBox("Connections") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    StatusDot(ok: isCapturing)
                    Text(sourceText)
                }
                HStack {
                    StatusDot(ok: model.snapshot.status == .connected, warn: model.snapshot.status == .stale)
                    Text(stripText)
                }
                HStack {
                    StatusDot(ok: model.deckClients > 0)
                    Text(deckText)
                }
                if let frame = model.snapshot.frame {
                    Text(details(frame))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    private var network: some View {
        GroupBox("Stream Deck on another computer") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle(
                        "Allow a Stream Deck on another computer",
                        isOn: Binding(get: { model.networkEnabled }, set: { model.setNetwork($0) })
                    )
                    .disabled(model.networkBusy)
                    if model.networkBusy { ProgressView().controlSize(.small) }
                }
                if let words = model.networkSecret {
                    HStack {
                        Text("Secret").fontWeight(.medium)
                        Text(words).font(.body.monospaced()).textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(words, forType: .string)
                        }
                        Button("New Secret…") { confirmingNewSecret = true }
                            .disabled(model.networkBusy)
                    }
                    Text(
                        "In the Stream Deck app on the other computer, choose this helper under Helper (all keys) "
                            + "and type the secret. It's kept in your login keychain."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else if !model.networkEnabled {
                    Text("Off: only the Stream Deck app on this Mac can connect.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let notice = model.deckNotice {
                    // Wraps rather than truncating: the window is only as tall as it was made.
                    Text(notice).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
        .alert("Replace the secret?", isPresented: $confirmingNewSecret) {
            Button("Replace", role: .destructive) { model.replaceSecret() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Stream Decks on other computers disconnect until you type the new secret in the plugin.")
        }
    }

    private var slots: some View {
        GroupBox("Slots") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(0..<Spec.barButtons.count, id: \.self) { bar in
                    HStack(spacing: 4) {
                        Text("Bar \(bar + 1)").font(.caption).frame(width: 40, alignment: .leading)
                        ForEach(0..<Spec.barButtons[bar], id: \.self) { button in
                            let index = bar * 12 + button
                            Button {
                                model.press(slot: index)
                            } label: {
                                SlotCell(slot: slot(index), icon: slot(index).flatMap { model.icons[$0.iconID] })
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text(model.lastKeyMessage)
                    .font(.caption)
                Text("Dimmed grey: unusable · Blue: not enough mana · Gold border: proc glow · Red corner: out of range")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(4)
        }
    }

    private var settings: some View {
        GroupBox("Settings") {
            HStack {
                Text("Show in")
                Picker("Show in", selection: $model.presentation) {
                    ForEach(Presentation.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Spacer()
            }
            .padding(4)
        }
    }

    // MARK: Text

    private var isCapturing: Bool {
        if case .capturing = model.snapshot.source { return true }
        return false
    }

    private var sourceText: String {
        switch model.snapshot.source {
        case .noPermission: return "Waiting for Screen Recording permission"
        case .noWindow: return "WoW window not found"
        case .capturing(let title, let w, let h):
            return "Capturing “\(title)” at \(w)×\(h), \(Int(model.snapshot.framesPerSecond)) fps"
        case .failed(let message): return "Capture failed: \(message)"
        }
    }

    private var deckText: String {
        if model.deckClients > 0 {
            return model.deckClients == 1 ? "Stream Deck plugin connected" : "\(model.deckClients) Stream Deck plugins connected"
        }
        let port = DeckMessage.defaultPort
        return model.networkSecret == nil
            ? "Stream Deck plugin not connected (listening on 127.0.0.1:\(port))"
            : "Stream Deck plugin not connected (listening on port \(port), on this Mac and the network)"
    }

    private var stripText: String {
        switch model.snapshot.status {
        case .searching:
            switch model.snapshot.lastFailure {
            case nil: return "Strip not found yet (is the addon loaded and the strip shown?)"
            case .noMarker:
                return "Strip not found: no marker in the window. Is the strip shown, and is the display "
                    + "at its native resolution rather than a scaled (HiDPI) mode?"
            case .badChecksum, .badMarker:
                return "Strip found but unreadable. Check that render scale is 100% and the display "
                    + "is at its native resolution rather than a scaled (HiDPI) mode."
            case .offImage: return "Strip found but cut off by the window edge. Move it with /sdb pos."
            case .badVersion(let v):
                return "Strip is format version \(v), but this helper reads version \(Spec.version). "
                    + "Update the addon or the helper."
            }
        case .stale: return "Strip lost — no good frame for a few seconds"
        case .connected:
            guard let g = model.snapshot.geometry else { return "Strip connected" }
            return "Strip connected at (\(g.originX), \(g.originY)), block \(String(format: "%.1f", g.pitch)) px"
        }
    }

    private func details(_ f: StripFrame) -> String {
        var parts = ["sequence \(f.sequence)"]
        parts.append(f.flags.inCombat ? "in combat" : "out of combat")
        parts.append(f.flags.bindingsApplied ? "keybinds applied" : "keybinds not applied")
        if f.flags.bindingsPending { parts.append("keybinds pending") }
        if f.flags.countsSecret { parts.append("counts secret") }
        if let failure = model.snapshot.lastFailure { parts.append("last error: \(failure)") }
        return parts.joined(separator: " · ")
    }

    private func slot(_ i: Int) -> SlotState? {
        guard let f = model.snapshot.frame, i < f.slots.count else { return nil }
        return f.slots[i]
    }
}

struct StatusDot: View {
    var ok: Bool
    var warn = false

    var body: some View {
        Circle()
            .fill(ok ? Color.green : (warn ? Color.orange : Color.red))
            .frame(width: 9, height: 9)
    }
}

struct SlotCell: View {
    var slot: SlotState?
    var icon: NSImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 5)
                .fill(fill)
            if let icon, let slot, slot.hasAction {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .saturation(slot.usable || slot.noMana ? 1 : 0)
                    .brightness(slot.usable || slot.noMana ? 0 : -0.35)
                    .overlay(slot.noMana ? Color.blue.opacity(0.45) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(
                    slot?.glow == true ? Color.yellow : Color.secondary.opacity(0.3),
                    lineWidth: slot?.glow == true ? 3 : 1)
            if let slot, slot.hasAction, icon == nil {
                Text(String(slot.iconID))
                    .font(.system(size: 8).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(3)
            }
            if let slot, slot.hasCount {
                Text(slot.count.map(String.init) ?? "?")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 1)
                    .padding(3)
            }
            if let slot, slot.rangeApplies && !slot.inRange {
                Triangle().fill(Color.red)
                    .frame(width: 10, height: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(2)
            }
        }
        .frame(width: 52, height: 52)
        .help(tooltip)
    }

    private var fill: Color {
        guard let slot, slot.hasAction else { return Color.black.opacity(0.35) }
        if slot.noMana { return Color.blue.opacity(0.7) }
        return slot.usable ? Color.green.opacity(0.55) : Color.gray.opacity(0.6)
    }

    private var tooltip: String {
        guard let slot, slot.hasAction else { return "Empty · click to press its key in WoW" }
        var parts = ["Icon \(slot.iconID)", slot.usable ? "usable" : "unusable"]
        if slot.noMana { parts.append("not enough mana") }
        if slot.glow { parts.append("proc glow") }
        if slot.rangeApplies { parts.append(slot.inRange ? "in range" : "out of range") }
        if slot.hasCount { parts.append("count \(slot.count.map(String.init) ?? "unreadable")") }
        return parts.joined(separator: ", ") + " · click to press its key in WoW"
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

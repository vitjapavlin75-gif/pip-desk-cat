import SwiftUI
import AppKit

enum Layout {
    static let width: CGFloat = 360
    static let topH: CGFloat = 270     // speech bubbles grow upward from the pet
    static let petH: CGFloat = 160
    static let bottomH: CGFloat = 360  // question card grows downward from the pet
    static var height: CGFloat { topH + petH + bottomH }
}

let clay = Color(red: 0.85, green: 0.47, blue: 0.34)
let clayDark = Color(red: 0.72, green: 0.36, blue: 0.25)
let cream = Color(red: 0.99, green: 0.93, blue: 0.86)
let ink = Color(red: 0.16, green: 0.12, blue: 0.11)

// MARK: - Click-through support: every interactive piece reports its frame.

struct HotKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    func hot() -> some View {
        background(GeometryReader { g in Color.clear.preference(key: HotKey.self, value: [g.frame(in: .named("root"))]) })
    }
}

// MARK: - Root

struct RootView: View {
    @ObservedObject var store: PetStore
    var onPetClick: () -> Void
    var onPetMenu: (NSEvent, NSView) -> Void
    var onDragEnd: () -> Void
    var onHotRects: ([CGRect]) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                BubbleStack(store: store)
            }
            .frame(width: Layout.width, height: Layout.topH)

            ZStack {
                PetCreature(store: store)
                    .frame(width: 150, height: 160)
                DragClickCatcher(onClick: onPetClick, onMenu: onPetMenu, onDragEnd: onDragEnd)
                    .frame(width: 112, height: 140)
                    .hot()
            }
            .frame(width: Layout.width, height: Layout.petH)

            VStack(spacing: 6) {
                if let p = store.pending.first {
                    QuestionCard(store: store, pending: p, index: 1, total: store.pending.count)
                        .id(p.id)
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if !store.working.isEmpty {
                    WorkingChips(sessions: store.working)
                }
                Spacer(minLength: 0)
            }
            .frame(width: Layout.width, height: Layout.bottomH)
        }
        .frame(width: Layout.width, height: Layout.height)
        .coordinateSpace(name: "root")
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.pending.map(\.id))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.notices.map(\.id))
        .onPreferenceChange(HotKey.self) { onHotRects($0) }
    }
}

// MARK: - The pet: your cat drawing, animated

let catImage: NSImage? = {
    if let url = Bundle.main.url(forResource: "cat", withExtension: "png") { return NSImage(contentsOf: url) }
    if let p = ProcessInfo.processInfo.environment["PIP_CAT"] { return NSImage(contentsOfFile: p) }
    return nil
}()

struct PetCreature: View {
    @ObservedObject var store: PetStore

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            creature(t: t, mood: store.mood(at: ctx.date))
        }
    }

    @ViewBuilder
    func creature(t: Double, mood: Mood) -> some View {
        let m = motion(t: t, mood: mood)
        ZStack {
            Ellipse().fill(Color.black.opacity(0.2))
                .frame(width: 78 - m.lift * 1.4, height: 11)
                .offset(y: 66)

            Group {
                if let img = catImage {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "cat.fill").resizable().aspectRatio(contentMode: .fit).foregroundStyle(.gray)
                }
            }
            .frame(height: 136)
            .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            .brightness(mood == .sleepy ? -0.08 : 0)
            .scaleEffect(x: m.sx, y: m.sy, anchor: .bottom)
            .rotationEffect(.degrees(m.tilt), anchor: .bottom)
            .offset(x: m.dx, y: -m.lift)

            BadgeView(t: t, mood: mood)
                .offset(x: 50, y: -58 - m.lift)
        }
    }

    struct Motion { var lift = 0.0, sx = 1.0, sy = 1.0, tilt = 0.0, dx = 0.0 }

    func motion(t: Double, mood: Mood) -> Motion {
        var m = Motion()
        switch mood {
        case .idle:
            let b = sin(t * 2.0)
            m.sy = 1 + 0.022 * b; m.sx = 1 - 0.01 * b
            m.tilt = sin(t * 0.45) * 2.5            // slow look-around sway
        case .sleepy:
            let b = sin(t * 1.0)
            m.sy = 0.95 + 0.03 * b; m.sx = 1.03 - 0.012 * b; m.tilt = -3
        case .working:
            let p = abs(sin(t * 5.0))
            m.lift = p * 8
            m.sy = 0.95 + 0.07 * p; m.sx = 1.03 - 0.04 * p
            m.tilt = sin(t * 2.5) * 3
        case .happy:
            let p = abs(sin(t * 6.0))
            m.lift = p * 20
            m.sy = 0.9 + 0.13 * p; m.sx = 1.07 - 0.09 * p
            m.tilt = sin(t * 12) * 5
        case .asking:
            m.tilt = sin(t * 2.0) * 8                // curious head tilt
            m.sy = 1 + 0.02 * sin(t * 4)
        case .alert:
            m.dx = sin(t * 28) * 1.8
            m.lift = abs(sin(t * 3)) * 4
        }
        return m
    }
}

struct BadgeView: View {
    let t: Double
    let mood: Mood
    var body: some View {
        switch mood {
        case .asking:
            badge("?", Color(red: 0.25, green: 0.45, blue: 0.95)).offset(y: sin(t * 3) * 3)
        case .alert:
            badge("!", Color(red: 0.93, green: 0.42, blue: 0.13)).scaleEffect(1 + 0.08 * sin(t * 8))
        case .sleepy:
            ZStack {
                ForEach(0..<3) { i in
                    let phase = fmod(t * 0.5 + Double(i) / 3, 1)
                    Text("z").font(.system(size: 10 + phase * 8, weight: .heavy, design: .rounded))
                        .foregroundStyle(ink.opacity(0.6 * (1 - phase)))
                        .offset(x: phase * 14, y: -phase * 26)
                }
            }
        case .happy:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 20))
                .foregroundStyle(.white, Color(red: 0.2, green: 0.7, blue: 0.4))
                .scaleEffect(1 + 0.1 * sin(t * 10))
        default:
            EmptyView()
        }
    }

    func badge(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 15, weight: .black, design: .rounded)).foregroundStyle(.white)
            .frame(width: 24, height: 24).background(Circle().fill(c)).shadow(radius: 2, y: 1)
    }
}

// MARK: - Drag / click / right-click on the pet

struct DragClickCatcher: NSViewRepresentable {
    var onClick: () -> Void
    var onMenu: (NSEvent, NSView) -> Void
    var onDragEnd: () -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }
    func updateNSView(_ v: CatcherView, context: Context) {
        v.onClick = onClick; v.onMenu = onMenu; v.onDragEnd = onDragEnd
    }

    final class CatcherView: NSView {
        var onClick: (() -> Void)?
        var onMenu: ((NSEvent, NSView) -> Void)?
        var onDragEnd: (() -> Void)?
        private var startMouse: NSPoint = .zero
        private var startOrigin: NSPoint = .zero
        private var moved = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) {
            startMouse = NSEvent.mouseLocation
            startOrigin = window?.frame.origin ?? .zero
            moved = false
        }
        override func mouseDragged(with e: NSEvent) {
            let p = NSEvent.mouseLocation
            let dx = p.x - startMouse.x, dy = p.y - startMouse.y
            if abs(dx) + abs(dy) > 3 { moved = true }
            if moved { window?.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)) }
        }
        override func mouseUp(with e: NSEvent) {
            if moved { onDragEnd?() } else { onClick?() }
        }
        override func rightMouseDown(with e: NSEvent) { onMenu?(e, self) }
    }
}

// MARK: - Speech bubbles above the pet

struct BubbleStack: View {
    @ObservedObject var store: PetStore

    var body: some View {
        let items = Array(store.notices.prefix(3))
        VStack(alignment: .trailing, spacing: 6) {
            if store.notices.count > 3 {
                Text("+\(store.notices.count - 3) more")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(.regularMaterial))
                    .hot()
            }
            ForEach(items) { s in
                NoticeRow(session: s, onOpen: { store.open(s) }, onDismiss: { store.dismiss(s) })
                    .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, items.isEmpty ? 0 : 2)
    }
}

struct NoticeRow: View {
    let session: SessionInfo
    var onOpen: () -> Void
    var onDismiss: () -> Void
    @State private var hover = false

    var body: some View {
        let done = session.status == .done
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: done ? "checkmark.circle.fill" : "exclamationmark.bubble.fill")
                .font(.system(size: 17))
                .foregroundStyle(done ? Color(red: 0.2, green: 0.68, blue: 0.4) : Color(red: 0.93, green: 0.45, blue: 0.15))
            VStack(alignment: .leading, spacing: 2) {
                Text(done ? "Done · \(session.project)" : "\(session.project) needs you")
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(session.message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(hover ? 6 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 18, height: 18).background(Circle().fill(Color.primary.opacity(hover ? 0.08 : 0)))
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: 300, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onHover { hover = $0 }
        .help(session.app == nil ? "Dismiss" : "Click to jump back to Claude")
        .hot()
    }
}

struct WorkingChips: View {
    let sessions: [SessionInfo]
    var body: some View {
        VStack(spacing: 4) {
            ForEach(sessions.prefix(3)) { s in
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                    Text(s.project).font(.system(size: 10.5, weight: .semibold, design: .rounded))
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(.regularMaterial))
                .help(s.message)
                .hot()
            }
        }
    }
}

/// Fixed-colour button: system prominent buttons turn grey because Pip is never the active app.
struct PipButton: ButtonStyle {
    var primary: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .opacity(enabled ? 1 : 0.5)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(primary ? Color.white : Color.primary)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(primary ? clay : Color.primary.opacity(0.1)))
            .opacity(c.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - Question / permission card under the pet

struct QuestionCard: View {
    @ObservedObject var store: PetStore
    let pending: Pending
    let index: Int
    let total: Int

    @State private var picks: [Int: Set<String>] = [:]
    @State private var other: [Int: String] = [:]
    @State private var denyReason = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 12.5, weight: .bold, design: .rounded))
                Spacer()
                if total > 1 {
                    Text("\(index) of \(total)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 250)
            .fixedSize(horizontal: false, vertical: true)

            footer
        }
        .padding(12)
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(clay.opacity(0.55), lineWidth: 1.5))
        .hot()
    }

    var title: String {
        switch pending.kind {
        case .ask: return "\(pending.project) asks"
        case .reply: return "\(pending.project) asks"
        case .permission(let tool, _): return tool == "ExitPlanMode" ? "\(pending.project) has a plan" : "\(pending.project) wants to use \(tool)"
        }
    }

    @ViewBuilder var content: some View {
        switch pending.kind {
        case .ask(let items):
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, q in
                    questionView(i, q, autoSend: items.count == 1 && !q.multi)
                }
            }
        case .reply(let question, _):
            Text(question).font(.system(size: 12.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
        case .permission(_, let detail):
            Text(detail)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        }
    }

    @ViewBuilder func questionView(_ i: Int, _ q: QItem, autoSend: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !q.header.isEmpty {
                Text(q.header.uppercased()).font(.system(size: 9.5, weight: .heavy)).foregroundStyle(clayDark)
            }
            Text(q.question).font(.system(size: 12.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            ForEach(q.options, id: \.self) { o in
                let on = picks[i, default: []].contains(o.label)
                Button {
                    toggle(i, o.label, multi: q.multi)
                    if autoSend { send() }
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: q.multi ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                            .foregroundStyle(on ? clay : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(o.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)
                            if !o.detail.isEmpty {
                                Text(o.detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9).fill(on ? clay.opacity(0.13) : Color.primary.opacity(0.05)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            TextField("Other…", text: Binding(get: { other[i] ?? "" }, set: { other[i] = $0 }))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
                .onSubmit { if ready { send() } }
        }
    }

    @ViewBuilder var footer: some View {
        switch pending.kind {
        case .ask(let items):
            HStack {
                terminalButton
                Spacer()
                if !(items.count == 1 && !items[0].multi) || !(other[0] ?? "").isEmpty {
                    Button("Send") { send() }
                        .buttonStyle(PipButton(primary: true))
                        .disabled(!ready)
                        .keyboardShortcut(.return, modifiers: [])
                }
            }
        case .reply(_, let options):
            VStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, label in
                    Button { store.reply(pending, text: label) } label: { Text(label).frame(maxWidth: .infinity) }
                        .buttonStyle(PipButton(primary: i == 0))
                }
                TextField("Or type a reply…", text: $denyReason)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                    .onSubmit { store.reply(pending, text: denyReason) }
                HStack { terminalButton; Spacer() }
            }
        case .permission:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button { store.allow(pending) } label: { Text("Allow").frame(maxWidth: .infinity) }
                        .buttonStyle(PipButton(primary: true))
                    Button { store.deny(pending, reason: denyReason) } label: { Text("Deny").frame(maxWidth: .infinity) }
                        .buttonStyle(PipButton(primary: false))
                }
                TextField("Or tell Claude what to do instead…", text: $denyReason)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5))
                    .onSubmit { if !denyReason.isEmpty { store.deny(pending, reason: denyReason) } }
                HStack { terminalButton; Spacer() }
            }
        }
    }

    var terminalButton: some View {
        Button("Answer in Claude instead") { store.passToTerminal(pending) }
            .buttonStyle(.link).font(.system(size: 10.5))
    }

    // MARK: answer state

    func toggle(_ i: Int, _ label: String, multi: Bool) {
        var s = picks[i, default: []]
        if multi { if s.contains(label) { s.remove(label) } else { s.insert(label) } } else { s = [label]; other[i] = "" }
        picks[i] = s
    }

    var items: [QItem] { if case .ask(let q) = pending.kind { return q }; return [] }

    func answerText(_ i: Int) -> String {
        let typed = (other[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let q = items[i]
        let chosen = q.options.map(\.label).filter { picks[i, default: []].contains($0) }
        if q.multi { return (chosen + (typed.isEmpty ? [] : [typed])).joined(separator: ", ") }
        return typed.isEmpty ? (chosen.first ?? "") : typed
    }

    var ready: Bool { !items.isEmpty && items.indices.allSatisfy { !answerText($0).isEmpty } }

    func send() {
        guard ready else { return }
        var answers: [String: String] = [:]
        for (i, q) in items.enumerated() { answers[q.question] = answerText(i) }
        store.answer(pending, answers: answers)
    }
}

import SwiftUI

/// What the island shows right now.
enum IslandMode: Equatable {
    /// Notch-sized and empty.
    case closed
    /// A little wider than the notch, showing one live thing.
    case peek
    /// The panel with tabs.
    case open
    /// A short message, shown for a few seconds.
    case pop
}

/// Who wins the peek slot. Higher wins. A showing pop beats all of them.
enum PeekPriority {
    static let runningTask = 300
    /// A T3 Code agent waiting on an approval or an answer.
    static let agentNeedsYou = 260
    /// A meeting that starts within 10 minutes.
    static let meetingSoon = 230
    static let prayerCountdown = 200
    static let nowPlaying = 100
    /// A limit pinned to the island that is Running out. Below Now Playing, above markets.
    static let aiRunningOut = 75
    /// Pinned market symbols, only when turned on. Below everything in PRODUCT.md's list.
    static let markets = 50
    /// The idle look from Settings › Appearance. Anything live wins over it.
    static let idle = 1
}

/// One live thing for the closed island: a view on each side of the notch, and
/// optionally one short line under it, like the lyric being sung.
struct PeekContent {
    var leading: AnyView
    var trailing: AnyView
    var below: AnyView?

    init(@ViewBuilder leading: () -> some View, @ViewBuilder trailing: () -> some View) {
        self.leading = AnyView(leading())
        self.trailing = AnyView(trailing())
    }

    init(
        @ViewBuilder leading: () -> some View,
        @ViewBuilder trailing: () -> some View,
        @ViewBuilder below: () -> some View
    ) {
        self.init(leading: leading, trailing: trailing)
        self.below = AnyView(below())
    }
}

/// A peek that wants the slot, with its priority.
struct PeekCandidate {
    var priority: Int
    var content: PeekContent
    /// The widget that wants the slot. Nil for a running task.
    var widgetID: String? = nil
}

/// A short message that pops out of the notch for a few seconds.
struct Pop: Identifiable {
    var id = UUID()
    /// The widget that sent it, for usage stats.
    var source: String?
    var symbol: String?
    var title: String
    var detail: String?
    var duration: Duration = .seconds(4)
    var action: PopAction?
    /// A level from 0 to 1, drawn as a bar, like the volume.
    var level: Double?
    /// Pops with the same key replace each other instead of queueing, so holding a volume
    /// key updates one pop.
    var key: String?
    /// True when the sender plays its own sound, like the prayer pop. Then the pop sound
    /// from Settings › General stays quiet.
    var hasOwnSound = false
    /// True when the detail shows money or an account's name. It blurs while the screen is
    /// shared or recorded.
    var detailIsPrivate = false
}

/// One button inside a pop. Pressing it runs `perform` and closes the pop.
struct PopAction {
    var title: String
    var perform: @MainActor () -> Void
}

/// A long job (a download, a conversion, a timer) that reports its progress in peek.
@Observable
final class RunningTask: Identifiable {
    let id = UUID()
    var title: String
    var symbol: String
    /// From 0 to 1, or nil when the progress is unknown.
    var progress: Double?

    init(title: String, symbol: String, progress: Double? = nil) {
        self.title = title
        self.symbol = symbol
        self.progress = progress
    }
}

/// The island's shared state. Widgets show peeks and pops only through this object,
/// never through the window.
@Observable
final class Island {
    private(set) var isOpen = false
    /// True while the open island takes typing, like a Notes capture. The window controller
    /// then gives the panel keyboard focus, and hands it back when the island closes.
    private(set) var wantsKeyboard = false
    /// True when a shortcut opened the island. Then only Escape, the shortcut again, or a
    /// click outside closes it; the mouse leaving doesn't.
    private(set) var openedFromKeyboard = false
    /// True while the open island shows its list of keys instead of the page.
    var showsKeyList = false
    /// The open panel's selected tab: a widget id.
    var selectedTab: String? {
        didSet { watchCapture() }
    }
    private(set) var currentPop: Pop?
    private(set) var tasks: [RunningTask] = []
    /// True while the screen is shared or recorded. It is checked only while it matters: the
    /// island is open on a tab in `privateTabs`, or a pop with a private detail shows. Then it
    /// is checked right away and every 2 seconds, so names and money blur before they draw.
    private(set) var isScreenCaptured = false

    /// Tabs whose pages blur names and money while the screen is shared, like the AI page with
    /// privacy mode on. The widget keeps this up to date with its setting.
    @ObservationIgnored var privateTabs: Set<String> = [] {
        didSet { watchCapture() }
    }

    /// True while the closed island may show money, like a pinned AI limit in dollars with
    /// privacy mode on. The widget keeps this up to date, so the screen is checked then too.
    @ObservationIgnored var privatePeek = false {
        didSet { watchCapture() }
    }

    /// What tells whether the screen is captured. Tests and render mode swap it.
    @ObservationIgnored var captureProbe: any ScreenCaptureProbe = WindowServerCaptureProbe() {
        didSet { watchCapture() }
    }

    /// Opens the Settings window, on a widget's page when given its id. The app sets this.
    @ObservationIgnored var showSettings: (String?) -> Void = { _ in }

    /// The island shortcut, like "⌥⌘G", for the list of keys. Nil when it isn't registered.
    @ObservationIgnored var openShortcut: () -> String? = { nil }

    /// Stretches or shortens every pop's duration. The app sets this from Settings.
    @ObservationIgnored var popScale: () -> Double = { 1 }

    /// Called when a pop starts to show. The app plays the pop sound from here.
    @ObservationIgnored var onPopShown: (Pop) -> Void = { _ in }

    /// Called when a pop's button is pressed, for usage stats.
    @ObservationIgnored var onPopAction: (Pop) -> Void = { _ in }

    /// The widgets' peeks. The widget layer sets this; it is read on every update.
    var widgetPeeks: () -> [PeekCandidate] = { [] }

    /// Where files dragged onto the island go: a widget's tab, and what it does with them.
    struct FileDropTarget {
        var tab: String
        var accept: ([URL]) -> Void
    }

    /// Set by the widget that takes dropped files (the Shelf). Nil: the island takes no drops.
    var fileDropTarget: FileDropTarget?

    /// Tabs whose pages take dropped files themselves, like the Tools tiles. While one of them
    /// is open, drags go to the page instead of `fileDropTarget`.
    @ObservationIgnored var pageDropTabs: Set<String> = []

    /// The tab that takes dragged web links (Tools, for the media downloader). A link dragged
    /// over the closed island opens it there. Nil: links open nothing.
    @ObservationIgnored var linkDropTab: String?

    /// Where each tab button is, in the island view's coordinates. A drag that rests on a tab
    /// switches to it.
    @ObservationIgnored var tabFrames: [String: CGRect] = [:]

    /// True when drags should go to the open page's own drop targets.
    var pageTakesDrops: Bool {
        isOpen && selectedTab.map(pageDropTabs.contains) == true
    }

    /// The tab under `point`, in the island view's coordinates.
    func tab(at point: CGPoint) -> String? {
        tabFrames.first { $0.value.contains(point) }?.key
    }

    private var queue: [Pop] = []
    private var popTimer: Task<Void, Never>?
    @ObservationIgnored private var captureCheck: Task<Void, Never>?

    static let captureInterval: Duration = .seconds(2)

    var mode: IslandMode {
        if isOpen { return .open }
        if currentPop != nil { return .pop }
        if activePeek != nil { return .peek }
        return .closed
    }

    /// The peek that wins the slot now, if any.
    var activePeek: PeekContent? { activeCandidate?.content }

    /// True when the showing peek has a line under the notch, so the island is taller.
    var peekHasBelow: Bool { mode == .peek && activePeek?.below != nil }

    /// The winning peek, with its priority.
    var activeCandidate: PeekCandidate? {
        Self.winner(of: taskPeeks + widgetPeeks())
    }

    // MARK: Open and close

    /// Opens the island, on `tab` if given. Pass `keyboard: true` when a shortcut opens it,
    /// so it takes the keyboard. An island that is already open keeps the keyboard it has.
    func open(tab: String? = nil, keyboard: Bool = false) {
        if let tab { selectedTab = tab }
        wantsKeyboard = keyboard || (isOpen && wantsKeyboard)
        openedFromKeyboard = keyboard || (isOpen && openedFromKeyboard)
        isOpen = true
        watchCapture()
    }

    /// Gives the open island the keyboard, after a click on it.
    func takeKeyboard() {
        guard isOpen else { return }
        wantsKeyboard = true
    }

    func close() {
        isOpen = false
        wantsKeyboard = false
        openedFromKeyboard = false
        showsKeyList = false
        watchCapture()
    }

    // MARK: Pops

    /// Queues a pop. Pops show one at a time, in the order they came. A pop with a key
    /// replaces the showing or waiting pop with the same key, and starts its time over.
    func pop(_ pop: Pop) {
        if let key = pop.key {
            if let current = currentPop, current.key == key {
                var replacement = pop
                replacement.id = current.id
                currentPop = replacement
                startPopTimer(for: replacement)
                watchCapture()
                return
            }
            if let index = queue.firstIndex(where: { $0.key == key }) {
                queue[index] = pop
                return
            }
        }
        queue.append(pop)
        if currentPop == nil { showNextPop() }
    }

    /// Closes the showing pop early, and shows the next one if there is one.
    func dismissPop() {
        guard let currentPop else { return }
        finishPop(currentPop.id)
    }

    /// Runs the showing pop's action, then closes the pop.
    func performPopAction() {
        guard let pop = currentPop else { return }
        onPopAction(pop)
        pop.action?.perform()
        finishPop(pop.id)
    }

    private func showNextPop() {
        defer { watchCapture() }
        guard !queue.isEmpty else {
            currentPop = nil
            return
        }
        let next = queue.removeFirst()
        currentPop = next
        onPopShown(next)
        startPopTimer(for: next)
    }

    private func startPopTimer(for pop: Pop) {
        popTimer?.cancel()
        popTimer = Task { [weak self] in
            try? await Task.sleep(for: pop.duration * (self?.popScale() ?? 1))
            guard !Task.isCancelled else { return }
            self?.finishPop(pop.id)
        }
    }

    private func finishPop(_ id: Pop.ID) {
        guard currentPop?.id == id else { return }
        popTimer?.cancel()
        popTimer = nil
        currentPop = nil
        showNextPop()
    }

    // MARK: Screen capture

    /// True while something private shows: the open island on a private tab, a pop with a
    /// private detail, or the closed island with a private peek.
    var showsPrivate: Bool {
        (isOpen && selectedTab.map(privateTabs.contains) == true) || currentPop?.detailIsPrivate == true
            || (!isOpen && privatePeek)
    }

    /// Checks the screen now and every 2 seconds while something private shows, and stops
    /// when nothing does. Called whenever what shows changes.
    private func watchCapture() {
        guard showsPrivate else {
            captureCheck?.cancel()
            captureCheck = nil
            return
        }
        checkCapture()
        guard captureCheck == nil else { return }
        captureCheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.captureInterval)
                guard !Task.isCancelled else { return }
                self?.checkCapture()
            }
        }
    }

    private func checkCapture() {
        let captured = captureProbe.isScreenCaptured()
        if captured != isScreenCaptured { isScreenCaptured = captured }
    }

    // MARK: Running tasks

    /// Starts a running task. It shows in peek until `endTask` is called.
    @discardableResult
    func startTask(title: String, symbol: String) -> RunningTask {
        let task = RunningTask(title: title, symbol: symbol)
        tasks.append(task)
        return task
    }

    func endTask(_ task: RunningTask) {
        tasks.removeAll { $0.id == task.id }
    }

    private var taskPeeks: [PeekCandidate] {
        guard let task = tasks.first else { return [] }
        return [PeekCandidate(priority: PeekPriority.runningTask, content: RunningTaskPeek.content(for: task))]
    }

    // MARK: Priority

    /// The highest-priority candidate. On a tie, the first one wins.
    static func winner(of candidates: [PeekCandidate]) -> PeekCandidate? {
        candidates.reduce(nil) { best, next in
            guard let best else { return next }
            return next.priority > best.priority ? next : best
        }
    }
}

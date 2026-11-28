import AppKit
import Foundation

// LocalMLX — a menu bar switch for the local mlx_lm server.
// Thin UI only: every action shells out to mlxctl, the single source of truth.

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Phase {
        case running
        case stopped
        case starting
        case stopping
        case error(String)

        var busy: Bool {
            switch self {
            case .starting, .stopping: return true
            default: return false
            }
        }

        var tint: NSColor {
            switch self {
            case .running: return .systemGreen
            case .starting, .stopping: return .systemOrange
            case .stopped: return .systemGray
            case .error: return .systemRed
            }
        }

        var text: String {
            switch self {
            case .running: return "Running"
            case .starting: return "Starting…"
            case .stopping: return "Stopping…"
            case .stopped: return "Stopped"
            case .error(let reason): return "Error: \(reason)"
            }
        }

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    private var statusItem: NSStatusItem!
    private var pollTimer: Timer?
    private var busyDeadline: Date?
    private var phase: Phase = .stopped {
        didSet { render() }
    }
    private var thinkingOn = true
    private var maxTokens = 131072
    private var modelName = ""
    private var modelNames: [String] = []

    private let defaults = UserDefaults.standard
    private let stopOnQuitKey = "stopServerOnQuit"
    private let tokenChoices = [2048, 8192, 32768, 131072]

    // MARK: paths

    private lazy var controlScript: URL = {
        if let saved = defaults.string(forKey: "controlScript"), !saved.isEmpty {
            return URL(fileURLWithPath: (saved as NSString).expandingTildeInPath)
        }
        if let home = ProcessInfo.processInfo.environment["MLX_SWITCHER_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home).appendingPathComponent("mlxctl")
        }
        return URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Projects/local-mlx-switcher/mlxctl")
    }()

    private var stateDir: URL {
        controlScript.deletingLastPathComponent().appendingPathComponent(".run")
    }

    private var logFile: URL { stateDir.appendingPathComponent("server.log") }

    private var endpoint: String {
        let port = ProcessInfo.processInfo.environment["MLX_PORT"] ?? "8080"
        return "http://127.0.0.1:\(port)"
    }

    private var stopOnQuit: Bool {
        get {
            if defaults.object(forKey: stopOnQuitKey) == nil { return true }
            return defaults.bool(forKey: stopOnQuitKey)
        }
        set { defaults.set(newValue, forKey: stopOnQuitKey) }
    }

    // MARK: menu items

    private let modelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
    private let serverItem = NSMenuItem(title: "Server", action: #selector(toggleServer), keyEquivalent: "t")
    private let thinkingItem = NSMenuItem(title: "Thinking", action: #selector(toggleThinking), keyEquivalent: "")
    private let tokensItem = NSMenuItem(title: "Max Tokens", action: nil, keyEquivalent: "")
    private let openItem = NSMenuItem(title: "Open Endpoint", action: #selector(openEndpoint), keyEquivalent: "")
    private let copyItem = NSMenuItem(title: "Copy Endpoint", action: #selector(copyEndpoint), keyEquivalent: "")
    private let logItem = NSMenuItem(title: "Show Server Log", action: #selector(showLog), keyEquivalent: "")
    private let quitItem = NSMenuItem(title: "Quit LocalMLX", action: #selector(quitApp), keyEquivalent: "q")

    // MARK: lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageLeft
            button.title = " MLX"
            button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        }

        statusItem.menu = buildMenu()
        statusItem.menu?.delegate = self
        render()
        refresh()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(pollTimer!, forMode: .common)
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        if stopOnQuit {
            runControl(["off"])
        }
    }

    // MARK: menu construction

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        modelItem.submenu = NSMenu()
        menu.addItem(modelItem)

        for item in [serverItem, thinkingItem, tokensItem] {
            item.target = self
            menu.addItem(item)
        }

        // Max Tokens submenu
        let tokensMenu = NSMenu()
        for choice in tokenChoices {
            let item = NSMenuItem(title: "\(choice)",
                                  action: #selector(selectTokens(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = choice
            tokensMenu.addItem(item)
        }
        tokensItem.submenu = tokensMenu

        menu.addItem(.separator())
        for item in [openItem, copyItem, logItem] {
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let stopOnQuitItem = NSMenuItem(title: "Stop Server When Quitting",
                                        action: #selector(toggleStopOnQuit),
                                        keyEquivalent: "")
        stopOnQuitItem.target = self
        stopOnQuitItem.tag = 99
        menu.addItem(stopOnQuitItem)

        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    private func render() {
        guard let button = statusItem?.button else { return }
        // A drawn, non-template dot keeps its colour in the menu bar; template
        // images are flattened to the system tint and lose the state colour.
        button.image = statusDot(phase.tint)
        button.toolTip = "Local MLX — \(phase.text)"

        serverItem.state = phase.isRunning ? .on : .off
        serverItem.title = phase.busy ? "Server (\(phase.text))" : "Server"
        serverItem.isEnabled = !phase.busy

        modelItem.title = modelName.isEmpty ? "Model" : "Model (\(modelName))"
        modelItem.isEnabled = !phase.busy && !modelNames.isEmpty
        modelItem.submenu?.items.enumerated().forEach { index, item in
            item.state = (item.title == modelName) ? .on : .off
            item.tag = index
        }

        thinkingItem.state = thinkingOn ? .on : .off
        thinkingItem.isEnabled = !phase.busy

        tokensItem.title = "Max Tokens (\(maxTokens))"
        tokensItem.isEnabled = !phase.busy
        tokensItem.submenu?.items.forEach { $0.state = ($0.tag == maxTokens) ? .on : .off }

        openItem.isEnabled = phase.isRunning
        copyItem.isEnabled = phase.isRunning
        logItem.isEnabled = FileManager.default.fileExists(atPath: logFile.path)

        if let item = statusItem.menu?.item(withTag: 99) {
            item.state = stopOnQuit ? .on : .off
        }
    }

    private func statusDot(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 11, height: 11)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: actions

    @objc private func toggleServer() {        if phase.isRunning {
            apply(["off"], busy: .stopping)
        } else {
            apply(["on"], busy: .starting)
        }
    }

    @objc private func toggleThinking() {
        let next = !thinkingOn
        thinkingOn = next
        render()
        // mlxctl restarts the server itself when it is running.
        apply(["thinking", next ? "on" : "off"], busy: phase.isRunning ? .stopping : phase)
    }

    @objc private func selectTokens(_ sender: NSMenuItem) {
        maxTokens = sender.tag
        render()
        apply(["maxtokens", "\(sender.tag)"], busy: phase.isRunning ? .stopping : phase)
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < modelNames.count else { return }
        let chosen = modelNames[sender.tag]
        guard chosen != modelName else { return }
        modelName = chosen
        render()
        // mlxctl restarts the server itself when one is running.
        apply(["model", chosen], busy: phase.isRunning ? .stopping : phase)
    }

    // Rebuild the Model submenu from models/ every time the menu opens, so a
    // newly downloaded model shows up without restarting the app.
    func menuWillOpen(_ menu: NSMenu) {
        let result = runControl(["models"])
        guard result.status == 0 else { return }

        var names: [String] = []
        var selected = ""
        for line in result.output.split(separator: "\n") {
            let isSelected = line.hasPrefix("* ")
            let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            names.append(name)
            if isSelected { selected = name }
        }
        modelNames = names
        if !selected.isEmpty { modelName = selected }

        let submenu = NSMenu()
        for (index, name) in names.enumerated() {
            let item = NSMenuItem(title: name, action: #selector(selectModel), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = (name == modelName) ? .on : .off
            submenu.addItem(item)
        }
        if names.isEmpty {
            let item = NSMenuItem(title: "No models in models/", action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
        }
        modelItem.submenu = submenu
        render()
    }

    private func apply(_ arguments: [String], busy: Phase) {
        phase = busy
        busyDeadline = Date().addingTimeInterval(45)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.runControl(arguments)
            DispatchQueue.main.async {
                self.busyDeadline = nil
                if result.status != 0 {
                    let reason = result.output.split(separator: "\n").last.map(String.init) ?? "failed"
                    self.phase = .error(reason)
                } else {
                    // Never leave the busy phase here: the poll below decides the real state.
                    self.phase = .stopped
                }
                self.refresh()
            }
        }
    }

    @objc private func openEndpoint() {
        if let url = URL(string: endpoint) { NSWorkspace.shared.open(url) }
    }

    @objc private func copyEndpoint() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(endpoint, forType: .string)
    }

    @objc private func showLog() {
        if FileManager.default.fileExists(atPath: logFile.path) {
            NSWorkspace.shared.open(logFile)
        }
    }

    @objc private func toggleStopOnQuit(_ sender: NSMenuItem) {
        stopOnQuit = !stopOnQuit
        sender.state = stopOnQuit ? .on : .off
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: polling

    private func refresh() {
        if phase.busy {
            // A stalled action must not freeze the menu: fall back to polling.
            if let deadline = busyDeadline, Date() < deadline { return }
            busyDeadline = nil
            phase = .stopped
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let result = self.runControl(["report"])
            var running = false
            var thinking = true
            var tokens = maxTokens
            for field in result.output.split(separator: " ") {
                let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
                let pair = trimmed.split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2 else { continue }
                switch pair[0] {
                case "state": running = (pair[1] == "running")
                case "model": modelName = pair[1]
                case "thinking": thinking = (pair[1] == "on")
                case "max_tokens": tokens = Int(pair[1]) ?? tokens
                default: break
                }
            }
            DispatchQueue.main.async {
                guard !self.phase.busy else { return }
                self.thinkingOn = thinking
                self.maxTokens = tokens
                self.phase = running ? .running : .stopped
            }
        }
    }

    // MARK: process

    @discardableResult
    private func runControl(_ arguments: [String]) -> (status: Int32, output: String) {
        guard FileManager.default.isExecutableFile(atPath: controlScript.path) else {
            return (127, "mlxctl not found at \(controlScript.path)")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [controlScript.path] + arguments

        var environment = ProcessInfo.processInfo.environment
        environment["MLX_STATE"] = stateDir.path
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:" + (environment["PATH"] ?? "")
        process.environment = environment

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do { try process.run() } catch {
            return (127, "could not run mlxctl: \(error.localizedDescription)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()

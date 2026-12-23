// Renders docs/demo.mp4 frame by frame; run it with Scripts/make-video.sh.
// The history panel is the real HistoryView, driven through its state and drawn offscreen.
// The desktop, the editor and the terminal around it are drawn here.
import AppKit
import CryptoKit
import SwiftUI

private let videoSize = CGSize(width: 1920, height: 1080)
private let framesPerSecond = 30
private let posterTime = 14.2

// MARK: Stage

private enum Scene { case title, editor, terminal, privacy, install }

private struct Stage {
    var scene = Scene.title
    var sceneStart = 0.0
    var sceneEnd = Double.infinity
    var caption = ""
    var detail = ""
    var captionStart = 0.0
    var keys: [String] = []
    var keysStart = -10.0
    var panel: CGImage?
    var panelStart = 0.0
    /// Set when the panel closes, to fade it out.
    var panelEnd = Double.infinity
    var editorLines: [EditorLine] = []
    var terminalLines: [TerminalLine] = []
}

private struct EditorLine {
    var text: String
    var style = Style.body
    var pastedAt = -10.0
    enum Style { case heading, body, code }
}

private struct TerminalLine {
    var text: String
    var isCommand = false
}

/// 0 to 1 with an ease-out, over `duration` seconds from `start`.
private func ramp(_ time: Double, from start: Double, over duration: Double = 0.25) -> Double {
    let x = min(max((time - start) / duration, 0), 1)
    return 1 - pow(1 - x, 3)
}

private struct StageView: View {
    let stage: Stage
    let time: Double
    let icon: NSImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.13, green: 0.12, blue: 0.33), Color(red: 0.05, green: 0.22, blue: 0.40)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            scene.opacity(min(ramp(time, from: stage.sceneStart, over: 0.4),
                              1 - ramp(time, from: stage.sceneEnd - 0.3, over: 0.3)))
        }
        .frame(width: videoSize.width, height: videoSize.height)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var scene: some View {
        switch stage.scene {
        case .title: title
        case .editor:
            ZStack(alignment: .topLeading) {
                editor.offset(x: 80, y: 60)
                if let panel = stage.panel {
                    let shown = min(ramp(time, from: stage.panelStart, over: 0.18), 1 - ramp(time, from: stage.panelEnd, over: 0.15))
                    Image(decorative: panel, scale: 1)
                        .resizable()
                        .frame(width: 880, height: 780)
                        .clipShape(RoundedRectangle(cornerRadius: 32))
                        .overlay { RoundedRectangle(cornerRadius: 32).strokeBorder(.black.opacity(0.15), lineWidth: 2) }
                        .shadow(color: .black.opacity(0.45), radius: 40, y: 20)
                        .opacity(shown)
                        .offset(x: 960, y: 90)
                }
                captionBar
            }
        case .terminal, .install:
            ZStack(alignment: .topLeading) {
                terminal.offset(x: 200, y: 60)
                captionBar
            }
        case .privacy: privacy
        }
    }

    private var title: some View {
        VStack(spacing: 28) {
            Image(nsImage: icon).resizable().frame(width: 260, height: 260)
            Text("Ditto Mac").font(.system(size: 104, weight: .bold))
            Text("L’historique du presse-papiers, au clavier")
                .font(.system(size: 46)).opacity(0.8)
        }
        .foregroundStyle(.white)
        .frame(width: videoSize.width, height: videoSize.height)
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 56) {
            Text("Ce qui est copié reste sur le Mac").font(.system(size: 72, weight: .bold))
            point(0, "lock.fill", "Historique chiffré sur le disque", "AES-GCM, clé dans le Trousseau")
            point(1, "key.fill", "Mots de passe ignorés", "Les contenus marqués confidentiels par les gestionnaires de mots de passe")
            point(2, "nosign", "Apps à ignorer", "Leurs copies ne sont pas enregistrées")
        }
        .foregroundStyle(.white)
        .frame(width: 1500, height: videoSize.height, alignment: .leading)
        .offset(x: 210)
    }

    private func point(_ index: Int, _ symbol: String, _ text: String, _ detail: String) -> some View {
        HStack(spacing: 40) {
            Image(systemName: symbol).font(.system(size: 52)).frame(width: 110, height: 110)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 26))
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.system(size: 46, weight: .semibold))
                Text(detail).font(.system(size: 34)).opacity(0.75)
            }
        }
        .opacity(ramp(time, from: stage.sceneStart + 0.6 + Double(index) * 0.8, over: 0.4))
    }

    private func windowBar(_ name: String, dark: Bool) -> some View {
        ZStack {
            HStack(spacing: 14) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                         Color(red: 0.16, green: 0.79, blue: 0.26)], id: \.self) {
                    Circle().fill($0).frame(width: 22, height: 22)
                }
                Spacer()
            }
            .padding(.leading, 26)
            Text(name).font(.system(size: 26, weight: .medium)).foregroundStyle(dark ? .white.opacity(0.7) : .black.opacity(0.6))
        }
        .frame(height: 64)
        .background(dark ? Color(white: 0.2) : Color(white: 0.92))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            windowBar("mise-en-production.md", dark: false)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(stage.editorLines.enumerated()), id: \.offset) { _, line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(line.style == .heading ? .system(size: 42, weight: .bold)
                            : line.style == .code ? .system(size: 28, design: .monospaced) : .system(size: 32))
                        .foregroundStyle(line.style == .code ? Color(red: 0.2, green: 0.2, blue: 0.6) : .black.opacity(0.85))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.yellow.opacity(0.55 * (1 - ramp(time, from: line.pastedAt + 0.8, over: 1.2))),
                                    in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(34)
            Spacer(minLength: 0)
        }
        .frame(width: 1240, height: 840, alignment: .topLeading)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 30, y: 14)
    }

    private var terminal: some View {
        VStack(alignment: .leading, spacing: 0) {
            windowBar("Terminal", dark: true)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(stage.terminalLines.enumerated()), id: \.offset) { _, line in
                    (line.isCommand
                        ? Text("$ ").foregroundColor(Color(red: 0.4, green: 0.85, blue: 0.5)) + Text(line.text).foregroundColor(.white)
                        : Text(line.text).foregroundColor(.white.opacity(0.72)))
                        .font(.system(size: 31, design: .monospaced))
                }
            }
            .padding(36)
            Spacer(minLength: 0)
        }
        .frame(width: 1520, height: 800, alignment: .topLeading)
        .background(Color(white: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 30, y: 14)
    }

    private var captionBar: some View {
        HStack(spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                Text(stage.caption).font(.system(size: 44, weight: .semibold))
                Text(stage.detail).font(.system(size: 31)).opacity(0.75)
            }
            .opacity(ramp(time, from: stage.captionStart, over: 0.35))
            Spacer()
            HStack(spacing: 14) {
                ForEach(Array(stage.keys.enumerated()), id: \.offset) { _, key in
                    Text(key).font(.system(size: 44, weight: .semibold))
                        .padding(.horizontal, 24).frame(minWidth: 88, minHeight: 88)
                        .foregroundStyle(.black.opacity(0.8))
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.4), radius: 0, y: 5)
                }
            }
            .opacity(1 - ramp(time, from: stage.keysStart + 1.1, over: 0.3))
        }
        .foregroundStyle(.white)
        .frame(width: 1760, height: 130)
        .offset(x: 80, y: 922)
    }
}

/// A frame with a play button: GitHub shows no player for a video of the repository, only a link.
private struct PosterView: View {
    let frame: CGImage

    var body: some View {
        Image(decorative: frame, scale: 1).resizable()
            .overlay(Color.black.opacity(0.25))
            .overlay {
                Image(systemName: "play.fill").font(.system(size: 90)).foregroundStyle(.white).offset(x: 8)
                    .frame(width: 220, height: 220)
                    .background(Color(red: 0.2, green: 0.35, blue: 0.95), in: Circle())
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: 1280, height: 720)
    }
}

// MARK: Panel

/// The app's panel content in a window that is never shown.
@MainActor
private final class OffscreenPanel {
    private static let size = NSSize(width: 440, height: 390)
    let model = AppModel()
    let state = HistoryPanelState()
    private let window: NSWindow
    private let view: NSView

    init() {
        let root = HistoryView(model: model, state: state, onClick: { _ in }, onPaste: { _, _ in },
                               onTogglePin: { _ in }, onDelete: { _ in })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Stands for the panel's material, which needs a real desktop behind it.
            .background(Color(white: 0.97))
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        view = hosting
        window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        settle(0.4)
        // Otherwise the field shows its text selected, as in a window without focus.
        window.makeFirstResponder(nil)
    }

    private func settle(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func snapshot() -> CGImage {
        settle(0.08)
        view.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(Self.size.width) * 2, pixelsHigh: Int(Self.size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = Self.size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage!
    }

    var results: [ClipItem] { model.store.search(state.query) }
}

// MARK: Script

@MainActor
private final class Director {
    var stage = Stage()
    private let panel = OffscreenPanel()
    private var events: [(time: Double, action: (Director, Double) -> Void)] = []
    /// End of what is scheduled so far.
    private(set) var clock = 0.0

    init() {
        seed()
        script()
    }

    private func seed() {
        let terminal = ("Terminal", "com.apple.Terminal"), safari = ("Safari", "com.apple.Safari")
        let file = panel.model.store.directory.appending(path: "values.yaml")
        try? Data("replicas: 3\n".utf8).write(to: file)
        func text(_ text: String, _ app: (String, String), _ minutes: Double) -> ClipItem {
            .text(text, date: Date().addingTimeInterval(-minutes * 60), sourceApp: app.0, sourceBundleID: app.1)
        }
        panel.model.store.seed([
            .files([file.path], date: Date().addingTimeInterval(-50 * 60), sourceApp: "Finder", sourceBundleID: "com.apple.finder"),
            text("docker compose up -d --build", terminal, 42),
            text("Réunion de lundi à 10 h", ("Notes", "com.apple.Notes"), 35),
            text("https://kubernetes.io/docs/concepts/", safari, 28),
            text("kubectl get pods -n staging", terminal, 21),
            text("terraform apply tfplan", terminal, 13),
            text("terraform plan -out=tfplan", terminal, 12),
            text("terraform init", terminal, 11),
            text("git push origin main", terminal, 3),
        ])
    }

    // MARK: Timeline helpers

    /// Runs `action` `delay` seconds after the previous event.
    private func after(_ delay: Double, _ action: @escaping (Director, Double) -> Void) {
        clock += delay
        events.append((clock, action))
    }

    private func scene(_ scene: Scene) {
        after(0) { $0.stage.scene = scene; $0.stage.sceneStart = $1; $0.stage.sceneEnd = .infinity; $0.stage.panel = nil; $0.stage.keys = [] }
    }

    private func endScene(after delay: Double) {
        clock += delay
        let end = clock
        events.append((end - 0.3, { director, _ in director.stage.sceneEnd = end }))
        events.sort { $0.time < $1.time }
    }

    private func caption(_ delay: Double, _ text: String, _ detail: String = "") {
        after(delay) { $0.stage.caption = text; $0.stage.detail = detail; $0.stage.captionStart = $1 }
    }

    /// Shows the keys, then applies what they do in the panel.
    private func press(_ delay: Double, _ keys: String..., then action: @escaping (Director, Double) -> Void) {
        after(delay) { director, time in
            director.stage.keys = keys
            director.stage.keysStart = time
            action(director, time)
        }
    }

    private func open(_ delay: Double) {
        press(delay, "⌃", "⌥", "V") { director, time in
            let state = director.panel.state
            state.query = ""; state.selection = 0; state.marked = []
            director.refresh()
            director.stage.panelStart = time + 0.1
            director.stage.panelEnd = .infinity
        }
    }

    private func type(_ delay: Double, _ text: String) {
        for (index, character) in text.enumerated() {
            after(index == 0 ? delay : 0.22) { director, _ in
                director.panel.state.query.append(character)
                director.refresh()
            }
        }
    }

    /// Closes the panel and inserts the selection where the marker line "…" is.
    private func paste(_ delay: Double) {
        press(delay, "↩") { director, time in
            let state = director.panel.state
            let results = director.panel.results
            let all = director.panel.model.store.history.items
            let items = state.marked.isEmpty ? [results[state.selection]]
                : state.marked.compactMap { id in all.first { $0.id == id } }
            director.stage.panelEnd = time
            let lines = items.map { EditorLine(text: $0.text ?? "", style: .code, pastedAt: time + 0.15) }
            if let index = director.stage.editorLines.firstIndex(where: { $0.text == "▏" }) {
                director.stage.editorLines.replaceSubrange(index...index, with: lines)
            }
            // As the app does: a single pasted entry moves to the top.
            if state.marked.isEmpty { director.panel.model.store.seed(items) }
        }
    }

    private func command(_ delay: Double, _ text: String, output: @escaping (Director) -> [String]) {
        after(delay) { director, _ in director.stage.terminalLines.append(TerminalLine(text: "", isCommand: true)) }
        for character in text {
            after(0.045) { director, _ in
                director.stage.terminalLines[director.stage.terminalLines.count - 1].text.append(character)
            }
        }
        after(0.4) { director, _ in director.stage.terminalLines += output(director).map { TerminalLine(text: $0) } }
    }

    private func refresh() { stage.panel = panel.snapshot() }

    // MARK: Scenes

    private func script() {
        scene(.title)
        endScene(after: 3.8)

        scene(.editor)
        after(0) { director, _ in
            director.stage.editorLines = [
                EditorLine(text: "Mise en production", style: .heading),
                EditorLine(text: "1. Pousser la branche"),
                EditorLine(text: "▏"),
            ]
        }
        caption(0, "Ouvrir l’historique", "⌃⌥V, depuis n’importe quelle app")
        open(1.6)
        caption(2.2, "Choisir, puis coller", "↑ ↓ pour naviguer, ↩ colle dans l’app active")
        press(1.2, "↓") { director, _ in director.panel.state.selection = 1; director.refresh() }
        press(0.8, "↑") { director, _ in director.panel.state.selection = 0; director.refresh() }
        paste(1.2)

        after(2.0) { director, _ in
            director.stage.editorLines += [EditorLine(text: "2. Vérifier les pods"), EditorLine(text: "▏")]
        }
        caption(0, "Chercher en quelques lettres", "Recherche floue façon fzf : kgp trouve « kubectl get pods »")
        open(0.9)
        type(1.0, "kgp")
        paste(2.6)

        after(2.0) { director, _ in
            director.stage.editorLines += [EditorLine(text: "3. Appliquer l’infrastructure"), EditorLine(text: "▏")]
        }
        caption(0, "Coller plusieurs éléments d’un coup", "⇥ les sélectionne, dans l’ordre voulu")
        open(0.9)
        type(0.8, "terraform")
        // In the order the commands are run, whatever their rank in the results.
        for name in ["init", "plan", "apply"] {
            press(name == "init" ? 0.9 : 1.0, "⇥") { director, _ in
                let state = director.panel.state
                guard let index = director.panel.results.firstIndex(where: { $0.title.contains(name) }) else {
                    fatalError("missing sample: \(name)")
                }
                state.mark(director.panel.results[index].id)
                state.selection = min(index + 1, director.panel.results.count - 1)
                director.refresh()
            }
        }
        paste(1.8)

        caption(2.2, "Filtrer par app", "@safari ne garde que ce qui vient de Safari")
        open(0.7)
        type(0.9, "@safari")
        caption(2.4, "Épingler", "⌘P garde un élément en tête, ⌘1…⌘9 collent les neuf premiers")
        press(1.0, "⌘", "P") { director, _ in
            let state = director.panel.state
            director.panel.model.store.togglePin(director.panel.results[state.selection])
            director.refresh()
        }
        after(1.3) { director, _ in
            director.panel.state.query = ""
            director.refresh()
        }
        endScene(after: 2.8)

        scene(.terminal)
        after(0) { director, _ in director.stage.terminalLines = [] }
        caption(0, "Aussi en ligne de commande", "dittomac lit l’historique, et se combine avec fzf, grep ou xargs")
        command(0.8, "dittomac list") { director in
            CLI.list(director.panel.model.store.history.ordered).split(separator: "\n")
                .map { $0.replacingOccurrences(of: "\t", with: "   ") }
        }
        command(1.6, "dittomac get 2") { director in
            [director.panel.model.store.history.ordered[1].text ?? ""]
        }
        endScene(after: 3.0)

        scene(.privacy)
        endScene(after: 7.0)

        scene(.install)
        after(0) { director, _ in director.stage.terminalLines = [] }
        caption(0, "Installer", "macOS 14 ou plus récent, avec Xcode pour compiler")
        command(0.8, "git clone https://github.com/terrygolaux/DittoMac.git") { _ in ["Cloning into 'DittoMac'..."] }
        command(0.5, "cd DittoMac") { _ in [] }
        command(0.2, "Scripts/install.sh") { _ in
            ["Installé : /Applications/DittoMac.app et ~/.local/bin/dittomac"]
        }
        caption(1.8, "Dernière étape : autoriser le collage", "Réglages Système > Confidentialité et sécurité > Accessibilité")
        endScene(after: 4.0)

        scene(.title)
        after(0) { director, _ in director.stage.keys = [] }
        clock += 3.0
    }

    func advance(to time: Double) {
        while let event = events.first, event.time <= time {
            events.removeFirst()
            event.action(self, event.time)
        }
    }
}

// MARK: Output

@main
struct MakeVideo {
    static func main() throws {
        guard UITestConfiguration.current != nil else {
            fatalError("Launch with -UITestMode, as Scripts/make-video.sh does: the real history must stay out of the video")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .aqua)
        guard let icon = NSImage(contentsOfFile: "DittoMac/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png") else {
            fatalError("Run from the root of the repository")
        }

        let director = Director()
        let width = Int(videoSize.width), height = Int(videoSize.height)
        let encoder = Process(), pipe = Pipe()
        encoder.executableURL = URL(filePath: "/usr/bin/env")
        encoder.arguments = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "bgra",
                             "-s", "\(width)x\(height)", "-r", "\(framesPerSecond)", "-i", "-",
                             "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-c:v", "libx264", "-preset", "medium", "-crf", "20",
                             "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                             "-movflags", "+faststart", "docs/demo.mp4"]
        encoder.standardInput = pipe
        try encoder.run()

        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let frames = Int(director.clock * Double(framesPerSecond))
        for frame in 0..<frames {
            try autoreleasepool {
                let time = Double(frame) / Double(framesPerSecond)
                director.advance(to: time)
                let renderer = ImageRenderer(content: StageView(stage: director.stage, time: time, icon: icon))
                guard let image = renderer.cgImage else { fatalError("Frame \(frame) not rendered") }
                context.draw(image, in: CGRect(origin: .zero, size: videoSize))
                try pipe.fileHandleForWriting.write(contentsOf: Data(bytes: context.data!, count: width * height * 4))
                if frame == Int(posterTime * Double(framesPerSecond)) {
                    let poster = ImageRenderer(content: PosterView(frame: context.makeImage()!)).cgImage!
                    let png = NSBitmapImageRep(cgImage: poster).representation(using: .png, properties: [:])!
                    try png.write(to: URL(filePath: "docs/demo.png"))
                }
            }
        }
        try pipe.fileHandleForWriting.close()
        encoder.waitUntilExit()
        guard encoder.terminationStatus == 0 else { fatalError("ffmpeg failed") }
        print("docs/demo.mp4: \(frames / framesPerSecond) s")
    }
}

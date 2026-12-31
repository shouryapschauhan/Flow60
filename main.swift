import AppKit
import SwiftUI
import UniformTypeIdentifiers

let mint = Color(red:0.39,green:0.94,blue:0.77)
let bg = Color(red:0.068,green:0.077,blue:0.097)
let allowed = ["mp4","mov","m4v"]
enum StateKind { case waiting, running, done, skipped, failed, cancelled }
struct Job: Identifiable {
    let id = UUID()
    let url: URL
    var state: StateKind = .waiting
    var amount: Double = 0
    var details = "Waiting"
    var output: URL?
    var pending: Bool { state == .waiting || state == .running }
}

final class QueueModel: ObservableObject {
    @Published var jobs = [Job]()
    @Published var hover = false
    // Start 1.2 with continuous motion even if the 1.1 default was saved.
    @Published var mode = MotionMode(rawValue: UserDefaults.standard.string(forKey:"motionMode") ?? "") ?? .smooth {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey:"motionMode") }
    }
    @Published var folder: URL? = UserDefaults.standard.url(forKey:"folder") {
        didSet {
            if let f = folder { UserDefaults.standard.set(f,forKey:"folder") }
            else { UserDefaults.standard.removeObject(forKey:"folder") }
        }
    }
    @Published var notice = ""
    var active: Engine?
    var busy: Bool { jobs.contains { $0.pending } }
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = allowed.compactMap { UTType(filenameExtension:$0) }
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        if panel.runModal() == .OK { folder = panel.url }
    }
    func add(_ urls: [URL]) {
        notice = ""
        for url in urls {
            guard url.isFileURL, allowed.contains(url.pathExtension.lowercased()) else {
                notice = "Choose MP4, MOV or M4V files."; continue
            }
            if jobs.contains(where:{$0.pending && $0.url.standardizedFileURL == url.standardizedFileURL}) {
                notice = "That video is already in the queue."; continue
            }
            jobs.append(Job(url:url))
        }
        advance()
    }
    func cancel(_ id:UUID) {
        guard let i = jobs.firstIndex(where:{$0.id == id}) else { return }
        if jobs[i].state == .running { active?.stop() }
        else if jobs[i].state == .waiting { jobs[i].state = .cancelled; jobs[i].details = "Cancelled" }
    }
    func retry(_ id:UUID) {
        if let i = jobs.firstIndex(where:{$0.id == id}) {
            jobs[i].state = .waiting; jobs[i].details = "Waiting"; jobs[i].amount = 0; advance()
        }
    }
    func advance() {
        guard active == nil, let i = jobs.firstIndex(where:{$0.state == .waiting}) else { return }
        let engine = Engine(mode:mode), job = jobs[i], dir = folder
        active = engine
        jobs[i].state = .running; jobs[i].details = "Reading video…"
        let token = ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"Converting video")
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {
                try engine.convert(job.url,folder:dir) { amount,label in
                    DispatchQueue.main.async {
                        if let j = self.jobs.firstIndex(where:{$0.id == job.id}) {
                            self.jobs[j].amount = amount; self.jobs[j].details = label
                        }
                    }
                }
            }
            DispatchQueue.main.async {
                ProcessInfo.processInfo.endActivity(token)
                self.active = nil
                if let j = self.jobs.firstIndex(where:{$0.id == job.id}) {
                    switch result {
                    case .success(let file):
                        self.jobs[j].output = file
                        self.jobs[j].state = file == nil ? .skipped : .done
                        self.jobs[j].details = file.map { output in
                            let note = engine.protectedFrames > 0 ? " · \(engine.protectedFrames) frames protected" : ""
                            return output.lastPathComponent + note
                        } ?? "Already 60 fps · Original kept"
                    case .failure(let err):
                        self.jobs[j].state = engine.cancelled ? .cancelled : .failed
                        self.jobs[j].details = engine.cancelled ? "Cancelled" : err.localizedDescription
                    }
                }
                self.advance()
            }
        }
    }
}

struct VideoRow: View {
    let job:Job
    @ObservedObject var model:QueueModel
    var body: some View {
        HStack(spacing:14) {
            Image(systemName:job.state == .done ? "checkmark.circle.fill" : job.state == .failed ? "exclamationmark.triangle" : "film")
                .font(.system(size:20)).foregroundStyle(job.state == .failed ? .orange : job.state == .done ? mint : .secondary)
                .frame(width:28)
            VStack(alignment:.leading,spacing:5) {
                Text(job.url.lastPathComponent).font(.system(size:13,weight:.medium)).lineLimit(1).truncationMode(.middle).help(job.url.path)
                Text(job.details).font(.system(size:12)).foregroundStyle(job.state == .failed ? Color.orange : .secondary).lineLimit(job.state == .failed ? 3 : 1).truncationMode(.middle).help(job.details)
                if job.state == .running { ProgressView(value:job.amount).tint(mint).controlSize(.small) }
            }
            Spacer(minLength:4)
            if job.state == .running { Text("\(Int(job.amount*100))%").monospacedDigit().foregroundStyle(mint) }
            if job.pending {
                Button { model.cancel(job.id) } label: { Image(systemName:"xmark.circle").font(.title3) }.buttonStyle(.plain).help("Cancel conversion")
            } else if job.state == .done || job.state == .skipped {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([job.output ?? job.url]) }
            } else { Button("Retry") { model.retry(job.id) } }
        }.padding(.vertical,12).padding(.horizontal,14).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }
}

struct MainView: View {
    @ObservedObject var model:QueueModel
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:10) {
                Image(systemName:"forward.fill").font(.system(size:18,weight:.bold)).foregroundStyle(mint)
                Text("Flow60").font(.system(size:25,weight:.bold,design:.rounded))
                Spacer()
                Label("On this Mac",systemImage:"lock.fill").foregroundStyle(.secondary).font(.callout)
            }
            Button(action:model.chooseFiles) {
                VStack(spacing:10) {
                    Image(systemName:model.hover ? "arrow.down.circle.fill" : "square.and.arrow.down")
                        .font(.system(size:model.jobs.isEmpty ? 36 : 25,weight:.medium)).foregroundStyle(mint)
                    Text(model.hover ? "Release to convert" : "Drop videos here").font(.system(size:22,weight:.semibold))
                    Text("MP4, MOV or M4V   →   60 fps MP4").font(.system(size:13)).foregroundStyle(.secondary)
                    Text("Choose videos").font(.system(size:13,weight:.semibold)).foregroundStyle(bg).padding(.horizontal,19).padding(.vertical,9).background(mint,in:Capsule()).padding(.top,3)
                }.frame(maxWidth:.infinity).frame(height:model.jobs.isEmpty ? 245 : 174)
                    .background(mint.opacity(model.hover ? 0.14 : 0.045),in:RoundedRectangle(cornerRadius:18))
                    .overlay(RoundedRectangle(cornerRadius:18).stroke(mint.opacity(model.hover ? 1:0.5),style:StrokeStyle(lineWidth:1.4,dash:[6,5])))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !model.notice.isEmpty { Text(model.notice).foregroundStyle(.orange).font(.callout) }
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Label("Motion", systemImage:"waveform.path").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Motion",selection:$model.mode) {
                        ForEach(MotionMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(width:300).disabled(model.busy)
                }
                Text(model.mode.detail)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack(spacing:9) {
                Image(systemName:"folder").foregroundStyle(.secondary)
                Text("Save to").foregroundStyle(.secondary)
                Text(model.folder?.path ?? "Same folder as original").lineLimit(1).truncationMode(.middle)
                Spacer()
                if model.folder != nil { Button("Reset") { model.folder = nil }.buttonStyle(.plain).foregroundStyle(mint) }
                Button("Change…",action:model.chooseFolder)
            }.disabled(model.busy)
            Divider()
            if model.jobs.isEmpty {
                VStack(alignment:.leading,spacing:9) {
                    Text("Conversion starts automatically").font(.headline)
                    Text("Flow60 estimates motion between frames and saves a smoother copy. Your original files stay untouched.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(.top,2)
                Spacer(minLength:0)
            } else {
                HStack {
                    Text("Queue").font(.headline)
                    Text("\(model.jobs.filter{ $0.pending }.count) remaining").foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear finished") { model.jobs.removeAll { !$0.pending }; model.notice = "" }.disabled(!model.jobs.contains{$0.pending == false})
                }
                ScrollView {
                    LazyVStack(spacing:7) { ForEach(model.jobs) { j in VideoRow(job:j,model:model) } }
                }.frame(maxHeight:.infinity)
            }
        }.padding(.horizontal,26).padding(.top,16).padding(.bottom,22)
        .frame(minWidth:555,maxWidth:.infinity,minHeight:590,maxHeight:.infinity)
        .background(bg).preferredColorScheme(.dark)
        .onDrop(of:[UTType.fileURL],isTargeted:$model.hover) { items in
            for item in items {
                item.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                    guard let data = data, let url = URL(dataRepresentation:data,relativeTo:nil) else { return }
                    DispatchQueue.main.async { model.add([url]) }
                }
            }
            return true
        }
    }
}

final class AppDelegate:NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = QueueModel()
    var window: NSWindow!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let top = NSMenuItem()
        menu.addItem(top)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle:"About Flow60",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Hide Flow60",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"Quit Flow60",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        top.submenu = appMenu
        let file = NSMenuItem(); menu.addItem(file)
        let fileMenu = NSMenu(title:"File")
        fileMenu.addItem(withTitle:"Choose Videos…",action:#selector(pick),keyEquivalent:"o").target = self
        fileMenu.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        file.submenu = fileMenu; NSApp.mainMenu = menu
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:650),styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = "Flow60"; window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(bg)
        window.appearance = NSAppearance(named:.darkAqua)
        window.contentView = NSHostingView(rootView:MainView(model:model))
        window.setContentSize(NSSize(width:640,height:650))
        window.contentMinSize = NSSize(width:555,height:590)
        window.delegate = self; window.isReleasedWhenClosed = false
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
    }
    @objc func pick() { model.chooseFiles() }
    func application(_ application:NSApplication, open urls:[URL]) {
        model.add(urls); window?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { true }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        if model.busy { NSApp.terminate(nil); return false }
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard model.busy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop converting and quit?"
        alert.informativeText = "Unfinished conversions will be cancelled. Originals and completed videos will stay in place."
        alert.addButton(withTitle:"Keep converting"); alert.addButton(withTitle:"Stop and quit")
        if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        model.jobs.removeAll { $0.state == .waiting }
        guard model.active != nil else { return .terminateNow }
        model.active?.stop()
        Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { timer in
            if self.model.active == nil { timer.invalidate(); sender.reply(toApplicationShouldTerminate:true) }
        }
        return .terminateLater
    }
}

if CommandLine.arguments.count >= 3 && CommandLine.arguments[1] == "--convert" {
    let options = CommandLine.arguments.dropFirst(3)
    let mode: MotionMode = options.contains("--standard") ? .standard :
                          (options.contains("--adaptive") ? .adaptive : .smooth)
    let engine = Engine(mode: mode)
    do {
        let file = try engine.convert(URL(fileURLWithPath:CommandLine.arguments[2]),folder:nil) { percent,label in print(label,Int(percent*100)) }
        print(file?.path ?? "Already 60 fps")
    } catch { print(error.localizedDescription); exit(1) }
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    app.run()
}

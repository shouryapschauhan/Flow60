import Foundation
import AVFoundation

struct ConversionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Clip {
    let rate: Double, duration: Double, width: Int, height: Int
    let audio: Bool, aac: Bool
    var label: String {
        let fps = abs(rate-rate.rounded()) < 0.001 ? String(Int(rate.rounded())) : String(format:"%.2f",rate)
        return "\(width) × \(height)   ·   \(fps) fps   ·   " + String(format:"%.2f s",duration)
    }
    init(_ url: URL) throws {
        let asset = AVURLAsset(url:url,options:[AVURLAssetPreferPreciseDurationAndTimingKey:true])
        guard let track = asset.tracks(withMediaType:.video).first else {
            throw ConversionError("No readable video. Try an MP4 or MOV downloaded to this Mac.")
        }
        rate = Double(track.nominalFrameRate)
        duration = track.timeRange.duration.seconds
        guard duration.isFinite, duration > 0, rate.isFinite, rate > 0 else {
            throw ConversionError("Could not read the video timing.")
        }
        let size = track.naturalSize.applying(track.preferredTransform)
        width = Int(abs(size.width).rounded())
        height = Int(abs(size.height).rounded())
        let sound = asset.tracks(withMediaType:.audio).first
        audio = sound != nil
        if let desc = sound?.formatDescriptions.first {
            aac = CMFormatDescriptionGetMediaSubType(desc as! CMFormatDescription) == kAudioFormatMPEG4AAC
        } else { aac = false }
    }
}

enum MotionMode: String, CaseIterable {
    case smooth = "Smooth"
    case standard = "Standard"
    case adaptive = "Adaptive"

    var detail: String {
        switch self {
        case .smooth: return "Tracks movement in both directions for smoother gestures."
        case .standard: return "Uses the original Flow60 interpolation for the full clip."
        case .adaptive: return "Repeats source frames during fast movement. Motion may stutter."
        }
    }

    var interpolation: String {
        let search = self == .smooth ? "me_mode=bidir:me=epzs:mb_size=16:search_param=48"
                                     : "me_mode=bilat:me=epzs:mb_size=16:search_param=16"
        return "minterpolate=fps=60:mi_mode=mci:mc_mode=aobmc:\(search):vsbmc=1:scd=fdiff:scd_threshold=8"
    }
}

final class Engine {
    let mode: MotionMode
    private(set) var protectedFrames = 0
    init(mode: MotionMode = .smooth) { self.mode = mode }
    private let lock = NSLock()
    private var stopped = false
    private var task: Process?
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        if let p = task, p.isRunning { p.terminate() }
    }
    func startTask(_ p: Process) throws {
        lock.lock()
        if stopped { lock.unlock(); throw CancellationError() }
        do { try p.run(); task = p; lock.unlock() }
        catch { lock.unlock(); throw ConversionError("Could not start the bundled converter. Restore the complete Flow60 app.") }
    }
    func finishTask(_ p: Process) throws {
        p.waitUntilExit()
        lock.lock(); task = nil; lock.unlock()
        if cancelled { throw CancellationError() }
    }
    static var helper: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
    }
    func convert(_ source: URL, folder: URL?, progress: (Double,String)->Void) throws -> URL? {
        let info = try Clip(source)
        if cancelled { throw CancellationError() }
        progress(0,info.label)
        if abs(info.rate-60) < 0.001 { return nil }
        let fm = FileManager.default
        let parent = folder ?? source.deletingLastPathComponent()
        let base = String(source.deletingPathExtension().lastPathComponent.prefix(90)) + "-60fps"
        let temp = parent.appendingPathComponent(".Flow60-" + UUID().uuidString + ".mp4")
        defer { try? fm.removeItem(at:temp) }
        guard fm.isWritableFile(atPath:parent.path) else { throw ConversionError("Choose a writable output folder, then retry.") }
        let frames = max(1,Int((info.duration*60).rounded()))
        let motion = info.rate < 59.9 && min(info.width,info.height) >= 32 && info.duration*info.rate >= 3
        let analyze = mode == .adaptive && motion
        var plan = MotionPlan()
        if analyze {
            progress(0, "Checking motion…")
            plan = try self.analyze(source, info:info, frames: frames) {
                progress(0.12 * $0, "Checking motion…")
            }
        }
        protectedFrames = plan.count
        let phase = analyze ? 0.12 : 0.0
        let status = analyze ? "Adaptive · \(plan.count) of \(frames) frames protected" : info.label
        progress(phase,status)
        let start = "setpts=PTS-STARTPTS,tpad=stop_mode=clone:stop=8"
        let interpolate = mode.interpolation
        // Place each change halfway between source timestamps on the constant-rate grid.
        let hold = "settb=AVTB,setpts=PTS-round(0.5/\(info.rate)/TB),fps=60:round=up:start_time=0"
        let finish = "tpad=stop_mode=clone:stop=12,trim=end_frame=\(frames),settb=1/60,setpts=N,pad=ceil(iw/2)*2:ceil(ih/2)*2"
        var graph: String
        if plan.count > 0 && plan.count < frames {
            // At opacity zero 'normal' selects B exactly. Disabled frames pass A through.
            let windows = plan.ranges.map { "between(n,\($0.lowerBound),\($0.upperBound))" }.joined(separator:"+")
            graph = "\(start),split[a][b];[a]\(interpolate)[smooth];[b]\(hold)[held];" +
                "[smooth][held]blend=all_opacity=0:enable='\(windows)',\(finish)"
        } else {
            let method = plan.count == frames ? hold : (motion ? interpolate : "fps=60")
            graph = "\(start),\(method),\(finish)"
        }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("Flow60-\(UUID().uuidString).txt")
        defer { try? fm.removeItem(at: script) }
        var filter = ["-vf",graph]
        if graph.utf8.count > 48000 {
            try graph.write(to:script,atomically:true,encoding:.utf8)
            filter = ["-/vf",script.path]
        }
        let p = Process(), pipe = Pipe()
        p.executableURL = Engine.helper
        var args = ["-nostdin","-hide_banner","-loglevel","error","-nostats","-progress","pipe:1","-n","-protocol_whitelist","file,pipe","-i",source.path,"-map","0:v:0","-map","0:a:0?","-map_chapters","-1"] + filter + ["-c:v","libx264","-preset","fast","-crf",mode == .smooth ? "15" : "17","-threads","4","-pix_fmt","yuv420p","-r","60","-fps_mode","cfr"]
        args += info.aac ? ["-c:a","copy"] : ["-c:a","aac","-b:a","192k"]
        args += ["-movflags","+faststart",temp.path]
        p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        try startTask(p)
        var buffer = Data(), lastError = ""
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let i = buffer.firstIndex(of:10) {
                let line = String(decoding:buffer[..<i],as:UTF8.self)
                buffer.removeSubrange(...i)
                if line.hasPrefix("frame="), let n = Int(line.dropFirst(6).trimmingCharacters(in:.whitespaces)) {
                    progress(min(0.99,phase+(1-phase)*Double(n)/Double(frames)),status)
                } else if line.contains("Error") || line.contains("denied") || line.contains("space left") {
                    lastError = String(line.prefix(220))
                }
            }
        }
        try finishTask(p)
        guard p.terminationStatus == 0 else {
            throw ConversionError(lastError.isEmpty ? "Conversion failed. Check free space and folder permissions." : lastError)
        }
        let rendered = try Clip(temp)
        guard abs(rendered.duration - Double(frames)/60) < 0.002, abs(rendered.rate-60)<0.01, !info.audio || rendered.audio else {
            throw ConversionError("Output timing or audio verification failed. The original is safe.")
        }
        if cancelled { throw CancellationError() }
        var n = 1
        while true {
            let suffix = n == 1 ? "" : "-\(n)"
            let destination = parent.appendingPathComponent(base + suffix + ".mp4")
            if !fm.fileExists(atPath:destination.path) {
                do { try fm.moveItem(at:temp,to:destination); return destination }
                catch let error as CocoaError where error.code == .fileWriteFileExists { }
            }
            n += 1
        }
    }
}

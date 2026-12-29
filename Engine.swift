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

final class Engine {
    private let lock = NSLock()
    private var stopped = false
    private var task: Process?
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        if let p = task, p.isRunning { p.terminate() }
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
        var chain = ["setpts=PTS-STARTPTS","tpad=stop_mode=clone:stop=8"]
        if motion {
            chain.append("minterpolate=fps=60:mi_mode=mci:mc_mode=aobmc:me_mode=bilat:me=epzs:mb_size=16:search_param=16:vsbmc=1:scd=fdiff:scd_threshold=8")
        } else { chain.append("fps=60") }
        chain += ["tpad=stop_mode=clone:stop=12","trim=end_frame=\(frames)","settb=1/60","setpts=N","pad=ceil(iw/2)*2:ceil(ih/2)*2"]
        let p = Process(), pipe = Pipe()
        p.executableURL = Engine.helper
        var args = ["-nostdin","-hide_banner","-loglevel","error","-nostats","-progress","pipe:1","-n","-protocol_whitelist","file,pipe","-i",source.path,"-map","0:v:0","-map","0:a:0?","-map_chapters","-1","-vf",chain.joined(separator:","),"-c:v","libx264","-preset","fast","-crf","17","-threads","4","-pix_fmt","yuv420p","-r","60","-fps_mode","cfr"]
        args += info.aac ? ["-c:a","copy"] : ["-c:a","aac","-b:a","192k"]
        args += ["-movflags","+faststart",temp.path]
        p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        lock.lock()
        if stopped { lock.unlock(); throw CancellationError() }
        do { try p.run(); task = p; lock.unlock() }
        catch { lock.unlock(); throw ConversionError("Could not start the bundled converter. Restore the complete Flow60 app.") }
        var buffer = Data(), lastError = ""
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let i = buffer.firstIndex(of:10) {
                let line = String(decoding:buffer[..<i],as:UTF8.self)
                buffer.removeSubrange(...i)
                if line.hasPrefix("frame="), let n = Int(line.dropFirst(6).trimmingCharacters(in:.whitespaces)) {
                    progress(min(0.99,Double(n)/Double(frames)),info.label)
                } else if line.contains("Error") || line.contains("denied") || line.contains("space left") {
                    lastError = String(line.prefix(220))
                }
            }
        }
        p.waitUntilExit()
        lock.lock(); task = nil; lock.unlock()
        if cancelled { throw CancellationError() }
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

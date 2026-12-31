import Foundation

// Compare small patches of luma so a moving hand is visible even in a mostly still shot.
struct MotionScore {
    let peak: Int
    let broad: Int

    init(_ previous: [UInt8], _ current: [UInt8], width: Int) {
        let height = current.count / width
        var largest = 0, strong = 0
        let side = 8
        for y in stride(from: 0, through: height-side, by: side/2) {
            for x in stride(from: 0, through: width-side, by: side/2) {
                var total = 0
                for row in y..<(y+side) {
                    let start = row*width+x
                    for i in start..<(start+side) {
                        let d = abs(Int(previous[i]) - Int(current[i]))
                        total += min(70, max(0, d-5))
                    }
                }
                let mean = total / (side*side)
                largest = max(largest,mean)
                if mean >= 12 { strong += 1 }
            }
        }
        peak = largest
        broad = strong
    }
}

struct MotionPlan {
    var ranges = [ClosedRange<Int>]()
    var count: Int { ranges.reduce(0) { $0 + $1.count } }

    mutating func protect(from: Double, to: Double, frames: Int) {
        // Pad each event by two output frames, closing very short gaps to avoid flicker.
        var start = max(0,Int(floor(from*60))-2)
        let end = min(frames-1,Int(ceil(to*60))+2)
        guard end >= start else { return }
        if let last = ranges.last, start <= last.upperBound + 4 {
            start = last.lowerBound
            ranges.removeLast()
            ranges.append(start...max(last.upperBound,end))
        } else { ranges.append(start...end) }
    }

}

extension Engine {
    // Use the same decoder, rotation and timestamp origin as the export. Resampling the
    // analysis stream gives variable-rate inputs a bounded, predictable time grid.
    func analyze(_ source: URL, info: Clip, frames: Int, progress: (Double)->Void) throws -> MotionPlan {
        let scale = 256.0 / Double(max(info.width,info.height))
        let width = max(8, Int((Double(info.width)*scale).rounded()))
        let height = max(8, Int((Double(info.height)*scale).rounded()))
        let rate = min(60.0, max(1.0, info.rate))
        let process = Process(), pipe = Pipe()
        process.executableURL = Engine.helper
        process.arguments = ["-nostdin","-loglevel","error","-protocol_whitelist","file,pipe","-i",source.path,
                             "-map","0:v:0","-vf","setpts=PTS-STARTPTS,scale=\(width):\(height):flags=area,format=gray,fps=\(rate)",
                             "-threads","1","-f","rawvideo","pipe:1"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try startTask(process)
        var plan = MotionPlan()
        var previous = [UInt8]()
        var step = 0
        let size = width * height
        while true {
            let data = pipe.fileHandleForReading.readData(ofLength: size)
            guard data.count == size else { break }
            let current = [UInt8](data)
            let time = Double(step)/rate
            if !previous.isEmpty {
                let score = MotionScore(previous,current,width:width)
                if score.peak >= 46 || score.broad >= 60 {
                    plan.protect(from:Double(step-1)/rate,to:time,frames:frames)
                }
            }
            previous = current
            step += 1
            if step % 12 == 0 { progress(min(1,time*60/Double(frames))) }
        }
        try finishTask(process)
        guard process.terminationStatus == 0, step > 0 else {
            throw ConversionError("Could not finish motion analysis. Try Standard mode.")
        }
        return plan
    }
}

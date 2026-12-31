import Foundation

let still = [UInt8](repeating:20,count:144*256)
let noise = [UInt8](repeating:24,count:still.count)
let quiet = MotionScore(still,noise,width:144)
precondition(quiet.peak == 0 && quiet.broad == 0)

var patch = still
for y in 32..<40 {
    for x in 84..<92 { patch[y*144+x] = 170 }
}
let local = MotionScore(still,patch,width:144)
precondition(local.peak >= 46 && local.broad < 60)
let wide = MotionScore(still,[UInt8](repeating:45,count:still.count),width:144)
precondition(wide.broad >= 60 && wide.peak < 46)

var plan = MotionPlan()
plan.protect(from:0,to:0.05,frames:120)
plan.protect(from:0.1,to:0.15,frames:120)
plan.protect(from:1.95,to:2,frames:120)
precondition(plan.ranges == [0...11,115...119])
precondition(plan.count == 17)

let engine = Engine()
precondition(engine.mode == .smooth)
precondition(engine.mode.interpolation.contains("me_mode=bidir"))
precondition(MotionMode.standard.interpolation.contains("me_mode=bilat"))
engine.stop()
do {
    _ = try engine.convert(URL(fileURLWithPath:CommandLine.arguments[1]),folder:nil) { _,_ in }
    fatalError("An already cancelled job converted a file")
} catch is CancellationError {}
print("Motion and cancellation tests passed")

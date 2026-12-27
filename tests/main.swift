import Foundation
var failures = 0
func check(_ ok: Bool, _ name: String) { print(ok ? "ok  " : "FAIL", name); if !ok { failures += 1 } }

for fps in [60.0, 120.0] {
    for k in [13.0, 20.0, 30.0] {
        var g = Glide(); g.stiffness = k; g.add(-90)
        var total = 0, t = 0.0, backwards = false, biggest = 0
        while g.isActive && t < 5 { let s = g.step(1 / fps); total += s; t += 1 / fps; if s > 0 { backwards = true }; biggest = max(biggest, abs(s)) }
        check(total == -90 && !backwards && t < 1, "one notch: 90px, stiffness \(Int(k)) @\(Int(fps))fps, \(Int(t * 1000))ms, largest frame \(biggest)px")
    }
}
var g = Glide(); var total = 0, wrong = false
for i in 0..<2000 { if i % 5 == 0 && i < 100 { g.add(90) }; let s = g.step(1 / 120); total += s; if s < 0 { wrong = true } }
check(total == 1800 && !wrong && !g.isActive, "20 overlapping notches scroll exactly 1800px, never backwards")
g.add(500); for _ in 0..<6 { _ = g.step(1 / 120) }; g.add(-90)
var after = 0, up = false; while g.isActive { let s = g.step(1 / 120); after += s; if s > 0 { up = true } }
check(after == -90 && !up, "reversing the wheel takes effect at once")

var p = NotchPacer(); var slow: [Double] = [], fast: [Double] = []
for i in 0..<10 { slow.append(p.boost(direction: 1, at: Double(i) * 0.15)) }
p = NotchPacer(); for i in 0..<60 { fast.append(p.boost(direction: 1, at: Double(i) * 0.01)) }
check(slow.allSatisfy { $0 == 1 }, "slow notches are all the same size")
check(zip(fast, fast.dropFirst()).allSatisfy { $1 >= $0 } && fast.last! == 3, "fast spinning ramps up steadily, capped at 3x")

let speeds = [0.0, 10, 30, 100, 300, 2000].map { AutoScroll.speed(offset: $0, factor: 1.5) }
check(speeds[0] == 0 && speeds[1] == 0, "autoscroll is still near the start point")
check(zip(speeds.dropFirst(), speeds.dropFirst(2)).allSatisfy { $1 < $0 } && speeds.last! == -12000, "autoscroll: farther is faster, with a cap \(speeds.map { Int($0) })")
check(AutoScroll.speed(offset: -100, factor: 1.5) == -speeds[3], "autoscroll up mirrors down")
for fps in [60.0, 120.0] {
    var uneven: [Double] = [], worst = 1.0
    for speed in stride(from: 5.0, through: 12_000, by: 7) {
        var c = AutoCadence(); let moves = (0..<1200).map { _ in c.step(speed: -speed, elapsed: 1 / fps, frame: 1 / fps) }
        let hits = moves.indices.filter { moves[$0] != 0 }, gaps = Set(zip(hits, hits.dropFirst()).map { $1 - $0 })
        if Set(moves.filter { $0 != 0 }).count != 1 || gaps.count > 1 || moves.contains(where: { $0 > 0 }) { uneven.append(speed) }
        if hits.count > 1 { let real = Double(-moves[hits[0]]) * fps / Double(hits[1] - hits[0]); worst = max(worst, real / speed, speed / real) }
    }
    check(uneven.isEmpty && worst < 1.51, "autoscroll moves evenly at every speed @\(Int(fps))fps, within \(Int((worst - 1) * 100))% of the ideal speed")
}
var c = AutoCadence()
let wobble = (0..<200).map { c.step(speed: $0 % 2 == 0 ? -174 : -186, elapsed: 1 / 120, frame: 1 / 120) }
check(Set(wobble).count == 1, "a shaky hand does not change the autoscroll rhythm")
check(c.step(speed: -360, elapsed: 2 / 120, frame: 1 / 120) == -6, "a skipped frame is caught up")
check(c.step(speed: 360, elapsed: 1 / 120, frame: 1 / 120) == 3 && c.step(speed: 0, elapsed: 1 / 120, frame: 1 / 120) == 0, "autoscroll reverses and stops at once")
let bad = [Double.nan, .infinity, -.infinity, 0, -50, 1e300]
check(bad.allSatisfy { (20...300).contains(Limits.clean($0, for: "step")) && (8...60).contains(Limits.clean($0, for: "stiffness")) && (0.2...6).contains(Limits.clean($0, for: "autoSpeed")) }, "tampered settings are forced into a safe range")
check([60.0, 90, 130].allSatisfy { Limits.clean($0, for: "step") == $0 } && [13.0, 20, 30].allSatisfy { Limits.clean($0, for: "stiffness") == $0 } && [0.75, 1.5, 3].allSatisfy { Limits.clean($0, for: "autoSpeed") == $0 }, "every menu choice still works unchanged")
exit(failures == 0 ? 0 : 1)

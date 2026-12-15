// procstat: sums memory / CPU / energy of every process an app is responsible for
// (the app itself plus its helpers, e.g. Chrome renderers or WebKit WebContent processes).
// Usage: procstat <responsible-pid>   → one JSON line
import Darwin
import Foundation

typealias RespFn = @convention(c) (pid_t) -> pid_t
let respFn: RespFn? = {
    guard let h = dlopen(nil, RTLD_NOW), let s = dlsym(h, "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(s, to: RespFn.self)
}()

guard CommandLine.arguments.count > 1, let root = pid_t(CommandLine.arguments[1]) else {
    print("usage: procstat <pid>"); exit(2)
}
var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
let n = proc_listallpids(nil, 0)
var pids = [pid_t](repeating: 0, count: Int(n) + 64)
let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
var count = 0; var foot: UInt64 = 0; var cpuNs: Double = 0; var energy: UInt64 = 0; var wakeups: UInt64 = 0
for p in pids.prefix(Int(got)) where p > 0 {
    let r = respFn?(p) ?? p
    guard r == root || p == root else { continue }
    var info = rusage_info_v6()
    let ok = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V6, $0) }
    }
    guard ok == 0 else { continue }
    count += 1
    foot += info.ri_phys_footprint
    cpuNs += Double(info.ri_user_time + info.ri_system_time) * Double(tb.numer) / Double(tb.denom)
    energy += info.ri_energy_nj
    wakeups += info.ri_interrupt_wkups + info.ri_pkg_idle_wkups
}
print("{\"procs\":\(count),\"footprintMB\":\(Double(foot)/1048576),\"cpuSec\":\(cpuNs/1e9),\"energyJ\":\(Double(energy)/1e9),\"wakeups\":\(wakeups)}")

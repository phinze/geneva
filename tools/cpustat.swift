// cpustat <pid> [interval-seconds]
//
// Prints a process's CPU usage as % of one core, measured by sampling its
// cumulative CPU time twice and differencing - the same thing Activity
// Monitor's %CPU column shows. Uses proc_pid_rusage(), which works for any
// same-user process with no entitlement and no task port, so it sidesteps
// both macOS 26's entitlement-gated `ps -o cputime` and `top`'s sandbox
// task-port wall.
//
// Build: swiftc -O tools/cpustat.swift -o .build/cpustat
// Usage: .build/cpustat $(pgrep -f GenevaExtension.appex/Contents/MacOS) 5

import Darwin
import Foundation

let args = CommandLine.arguments
guard args.count >= 2, let pid = Int32(args[1]) else {
    FileHandle.standardError.write(Data("usage: cpustat <pid> [interval-seconds]\n".utf8))
    exit(2)
}
let interval = args.count >= 3 ? (Double(args[2]) ?? 3.0) : 3.0

// ri_user_time / ri_system_time come back in nanoseconds.
func cpuNanos(_ pid: Int32) -> Double? {
    var info = rusage_info_v2()
    let rc = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
        ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
    }
    guard rc == 0 else { return nil }
    return Double(info.ri_user_time) + Double(info.ri_system_time)
}

guard let a = cpuNanos(pid) else {
    FileHandle.standardError.write(Data("pid \(pid) not found (or not readable)\n".utf8))
    exit(1)
}
Thread.sleep(forTimeInterval: interval)
guard let b = cpuNanos(pid) else {
    FileHandle.standardError.write(Data("pid \(pid) exited during sampling\n".utf8))
    exit(1)
}
let pct = (b - a) / (interval * 1_000_000_000) * 100
print(String(format: "pid=%d  CPU = %.1f%% of one core  (over %.0fs)", pid, pct, interval))

// ProcessCPUTime.swift

import Darwin

/// User + system CPU seconds this process has used so far, summed over all threads.
/// Callers diff two samples to get the CPU cost of a window.
func benchmarkProcessCPUTimeSeconds() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

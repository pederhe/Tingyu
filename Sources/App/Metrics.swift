import AppKit

func metrics() -> (cpu: Double, time: Double, memory: Double) {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    var info = task_vm_info()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info>.stride / 4)
    _ = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { buf in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), buf, &n)
        }
    }
    return (
        seconds(usage.ru_utime) + seconds(usage.ru_stime), ProcessInfo.processInfo.systemUptime,
        Double(info.phys_footprint) / 1e6
    )
}

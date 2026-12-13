import AppKit
import Darwin

extension NSRunningApplication {
    var idForDebug: String {
        "PID: \(processIdentifier) ID: \(bundleIdentifier ?? executableURL?.description ?? "")"
    }

    /// Launch Services sometimes keeps a record without a pid (processIdentifier == -1), e.g. Discord 2.0 started
    /// through its /Applications launcher stub. Recover the pid by executable path, and accept it only if Launch
    /// Services maps it back to this same app.
    var resolvedPid: pid_t? {
        let pid = processIdentifier
        if pid > 0 { return pid }
        guard let execPath = executableURL?.resolvingSymlinksInPath().path else { return nil }
        let count = proc_listallpids(nil, 0)
        if count <= 0 { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBytes { unsafe proc_listallpids($0.baseAddress, Int32($0.count)) }
        if filled <= 0 { return nil }
        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for candidate in pids.prefix(Int(filled)) where candidate > 0 {
            let len = pathBuf.withUnsafeMutableBufferPointer { unsafe proc_pidpath(candidate, $0.baseAddress, UInt32($0.count)) }
            if len <= 0 { continue }
            let path = pathBuf.withUnsafeBufferPointer { unsafe String(cString: $0.baseAddress!) }
            if path == execPath && NSRunningApplication(processIdentifier: candidate) == self {
                return candidate
            }
        }
        return nil
    }
}

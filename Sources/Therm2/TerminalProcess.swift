import Darwin
import Dispatch
import Foundation

struct TerminalProcess: Sendable {
    private static let pendingTerminations = DispatchGroup()
    private let info: proc_bsdinfo

    private var pid: pid_t { pid_t(info.pbi_pid) }
    var parentPID: pid_t { pid_t(info.pbi_ppid) }
    var hasExecuted: Bool { info.pbi_flags & UInt32(PROC_FLAG_EXEC) != 0 }

    init?(pid: pid_t) {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_status != SZOMB, info.pbi_flags & UInt32(PROC_FLAG_INEXIT) == 0 else { return nil }
        self.info = info
    }

    var executablePath: String? {
        // libproc's largest path buffer is PROC_PIDPATHINFO_MAXSIZE.
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard length > 0 else { return nil }
        return String(decoding: path.prefix(Int(length)), as: UTF8.self)
    }

    /// Only repeat a foreground SSH client on this PTY. A proxy or a
    /// background tunnel elsewhere in the process tree is not the session.
    var foregroundSSH: StartCommand? {
        let group = info.e_tpgid
        guard group > 0 else { return nil }
        for job in [self] + children where job.info.pbi_pgid == group &&
            job.info.e_tdev == info.e_tdev && job.info.pbi_status != SSTOP {
            guard let path = job.executablePath, path.hasSuffix("/ssh"),
                  let arguments = job.arguments, !arguments.isEmpty,
                  let current = job.currentProcess, current.info.e_tpgid == group,
                  current.executablePath == path else { continue }
            return StartCommand(executable: path, arguments: arguments)
        }
        return nil
    }

    private var arguments: [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return nil }

        // argc, executable path, NUL padding, argv, then environment.
        // Skip argv[0] and preserve empty arguments within the counted list.
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var rest = bytes.prefix(size).dropFirst(MemoryLayout<Int32>.size)
        guard count > 0, let end = rest.firstIndex(of: 0) else { return nil }
        rest = rest[end...].drop(while: { $0 == 0 })
        var result: [String] = []
        for index in 0..<count {
            guard let end = rest.firstIndex(of: 0),
                  let value = String(bytes: rest[..<end], encoding: .utf8) else { return nil }
            if index > 0 { result.append(value) }
            rest = rest[(end + 1)...]
        }
        return result
    }

    var children: [TerminalProcess] {
        var pids = [pid_t](repeating: 0, count: 16)
        while true {
            let count = pids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
            if count < pids.count {
                let children = pids.prefix(max(0, Int(count))).compactMap { childPID -> TerminalProcess? in
                    guard let child = TerminalProcess(pid: childPID), child.parentPID == pid else { return nil }
                    return child
                }
                // The parent can exit while libproc is enumerating its PIDs.
                return currentProcess == nil ? [] : children
            }
            pids = [pid_t](repeating: 0, count: pids.count * 2)
        }
    }

    var processTree: [TerminalProcess] {
        var processes = [self]
        var index = 0
        while index < processes.count {
            let children = processes[index].children
            processes.append(contentsOf: children)
            index += 1
        }
        return processes
    }

    static func terminateAll(_ processes: [TerminalProcess]) {
        // Signal children first and keep their identities even if their parents exit.
        let pending = processes.reversed().filter { process in
            guard let current = process.currentProcess, kill(current.pid, SIGTERM) == 0 else { return false }
            if current.info.pbi_status == SSTOP, process.currentProcess != nil {
                kill(current.pid, SIGCONT)
            }
            return true
        }
        guard !pending.isEmpty else { return }

        pendingTerminations.enter()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(500)) {
            defer { pendingTerminations.leave() }
            for process in pending where process.currentProcess != nil {
                kill(process.pid, SIGKILL)
            }
        }
    }

    static func waitForPendingTerminations() {
        pendingTerminations.wait()
    }

    private var currentProcess: TerminalProcess? {
        guard let current = TerminalProcess(pid: pid),
              current.info.pbi_start_tvsec == info.pbi_start_tvsec,
              current.info.pbi_start_tvusec == info.pbi_start_tvusec else { return nil }
        return current
    }
}

import Darwin
import Foundation

/// What the kernel says about processes that still run; a zombie counts as ended.
public enum LiveProcesses {
    private static let zombie: UInt32 = 5

    /// nil when the process has ended.
    public static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_status != zombie else { return nil }
        return info
    }

    /// Where a process works now.
    public static func folder(of pid: pid_t) -> URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    /// What a process of this user was started with, its own name first.
    static func arguments(of pid: pid_t) -> [String]? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard pid > 1, sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        // The path of the program, filled up with zeros, comes before them.
        let rest = bytes[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, omittingEmptySubsequences: false).prefix(max(0, count)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The group's members that still run, at most 256.
    public static func members(of group: pid_t) -> [pid_t] {
        guard group > 1 else { return [] }
        var pids = [pid_t](repeating: 0, count: 256)
        // A count of pids, not bytes.
        let count = proc_listpgrppids(group, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(max(0, min(Int(count), pids.count))).filter { info($0) != nil }
    }
}

/// A process group known by its members' start times, so a process that later gets the same id is never taken for it.
struct ProcessGroupRecord: Equatable {
    struct Member: Equatable {
        let pid: pid_t
        let startSeconds: UInt64, startMicroseconds: UInt64
    }

    let group: pid_t
    let members: [Member]

    /// nil when the group has no live member.
    init?(group: pid_t) {
        let members = LiveProcesses.members(of: group).compactMap { Self.member($0, of: group) }
        guard !members.isEmpty else { return nil }
        self.group = group
        self.members = members
    }

    /// One of the recorded processes still runs in the group.
    var isAlive: Bool {
        members.contains { Self.member($0.pid, of: group) == $0 }
    }

    private static func member(_ pid: pid_t, of group: pid_t) -> Member? {
        guard let info = LiveProcesses.info(pid), pid_t(info.pbi_pgid) == group else { return nil }
        return Member(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }
}

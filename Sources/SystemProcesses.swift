import Darwin
import Foundation

struct UserProcess {
    let id: pid_t
    let parentID: pid_t?
    let executablePath: String?
}

enum SystemProcesses {
    static func currentUser() -> [UserProcess]? {
        let userID = getuid()
        let scope = UInt32(PROC_UID_ONLY)
        let estimatedBytes = proc_listpids(scope, userID, nil, 0)
        guard estimatedBytes > 0 else { return nil }

        let pidSize = MemoryLayout<pid_t>.stride
        // The list can grow between the size query and the read.
        var processIDs = [pid_t](repeating: 0, count: Int(estimatedBytes) / pidSize + 64)
        let bytesRead = processIDs.withUnsafeMutableBytes {
            proc_listpids(scope, userID, $0.baseAddress, Int32($0.count))
        }
        guard bytesRead > 0 else { return nil }
        let ownID = getpid()
        return processIDs.prefix(Int(bytesRead) / pidSize).compactMap { processID in
            guard processID > 0, processID != ownID,
                  let info = activeProcessInfo(processID, owner: userID) else { return nil }
            let parentID = pid_t(exactly: info.pbi_ppid).flatMap { $0 > 1 && $0 != processID ? $0 : nil }
            return UserProcess(id: processID, parentID: parentID, executablePath: executablePath(processID))
        }
    }

    static func residentBytes(for processID: pid_t) -> UInt64? {
        var usage = rusage_info_v4()
        let status = withUnsafeMutableBytes(of: &usage) {
            proc_pid_rusage(processID, RUSAGE_INFO_V4, $0.baseAddress?.assumingMemoryBound(to: rusage_info_t?.self))
        }
        guard status == 0 else { return nil }
        let fallback = min(usage.ri_resident_size, usage.ri_phys_footprint)
        guard let memory = taskMemory(for: processID) else { return fallback }
        let compressed = min(memory.compressed, usage.ri_phys_footprint)
        return min(usage.ri_phys_footprint - compressed, memory.resident_size)
    }

    static func workingDirectory(for processID: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let infoSize = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(processID, PROC_PIDVNODEPATHINFO, 0, &info, infoSize) == infoSize else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            let path = bytes.prefix { $0 != 0 }
            return path.isEmpty ? nil : String(bytes: path, encoding: .utf8)
        }
    }

    static func arguments(for processID: pid_t) -> [String] {
        var key: [Int32] = [CTL_KERN, KERN_PROCARGS2, processID]
        var size = 0
        guard Darwin.sysctl(&key, 3, nil, &size, nil, 0) == 0, size > 4, size <= 1_048_576 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        let status = buffer.withUnsafeMutableBytes { Darwin.sysctl(&key, 3, $0.baseAddress, &size, nil, 0) }
        guard status == 0 else { return [] }
        return decodeArguments(buffer.prefix(size))
    }

    static func decodeArguments(_ buffer: ArraySlice<UInt8>) -> [String] {
        let headerSize = MemoryLayout<Int32>.size
        guard buffer.count > headerSize else { return [] }
        let argumentCount = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argumentCount > 0 else { return [] }

        // KERN_PROCARGS2 returns argc, the executable path, padding, argv, then the environment.
        let payload = buffer.dropFirst(headerSize)
        guard let executableEnd = payload.firstIndex(of: 0) else { return [] }
        var arguments = payload[executableEnd...].drop(while: { $0 == 0 })
        var decoded: [String] = []
        for _ in 0..<min(Int(argumentCount), 80) {
            guard let argumentEnd = arguments.firstIndex(of: 0) else { break }
            decoded.append(String(decoding: arguments[..<argumentEnd], as: UTF8.self))
            arguments = arguments[arguments.index(after: argumentEnd)...]
        }
        return decoded
    }

    private static func taskMemory(for processID: pid_t) -> task_vm_info_data_t? {
        var task: mach_port_name_t = 0
        guard task_name_for_pid(mach_task_self_, processID, &task) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, task) }

        var memory = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &memory) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? memory : nil
    }

    private static func activeProcessInfo(_ processID: pid_t, owner: uid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let infoSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, &info, infoSize) == infoSize,
              info.pbi_uid == owner, info.pbi_flags & UInt32(PROC_FLAG_INEXIT) == 0,
              info.pbi_status != UInt32(SZOMB) else { return nil }
        return info
    }

    private static func executablePath(_ processID: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(PATH_MAX))
        let size = buffer.withUnsafeMutableBytes {
            proc_pidpath(processID, $0.baseAddress, UInt32($0.count))
        }
        guard size > 0 else { return nil }
        return String(bytes: buffer.prefix(Int(size)).prefix { $0 != 0 }, encoding: .utf8)
    }
}

import Darwin
import Foundation
#if os(iOS)
  import os
#endif

/// What this app uses now and what iOS still lets it have.
public enum PhoneMemory {
  /// The number iOS judges an app by.
  public static var used: Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
  }

  /// Bytes left before iOS ends the app; nil where the system doesn't say (a Mac).
  public static var left: Int? {
    #if os(iOS) && !targetEnvironment(simulator)
      return Int(os_proc_available_memory())
    #else
      return nil
    #endif
  }

  public static var installed: Int { Int(ProcessInfo.processInfo.physicalMemory) }
}

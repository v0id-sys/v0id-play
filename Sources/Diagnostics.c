#include "Diagnostics.h"
#include <os/proc.h>
#include <mach/mach.h>
#include <sys/sysctl.h>
#include <sys/proc.h>
#include <unistd.h>
#include <string.h>

uint64_t vp_available_bytes(void) { return (uint64_t)os_proc_available_memory(); }

uint64_t vp_footprint_bytes(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    memset(&info, 0, sizeof(info));
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return UINT64_MAX;
    return (uint64_t)info.phys_footprint;
}

bool vp_debugger_attached(void) {
    int query[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc proc;
    memset(&proc, 0, sizeof(proc));
    size_t length = sizeof(proc);
    if (sysctl(query, 4, &proc, &length, NULL, 0) != 0) return false;
    return (proc.kp_proc.p_flag & P_TRACED) != 0;
}

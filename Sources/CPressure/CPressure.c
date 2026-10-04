#include "CPressure.h"
#include <mach/mach.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
static int read_sysctl(const char *key, void *out, size_t expected) {
 size_t size=expected;
 if(sysctlbyname(key,out,&size,NULL,0)!=0) return errno;
 return size==expected ? 0 : EIO;
}
uint64_t pm_ticks_to_ns(uint64_t ticks,uint32_t numer,uint32_t denom) {
 if(!denom)return UINT64_MAX;
 __uint128_t ns=(__uint128_t)ticks*numer/denom;
 return ns>UINT64_MAX?UINT64_MAX:(uint64_t)ns;
}
PMSystem pm_system(void) {
 PMSystem r={0}; mach_port_t host=mach_host_self();
 host_cpu_load_info_data_t cpu={0}; mach_msg_type_number_t n=HOST_CPU_LOAD_INFO_COUNT;
 r.cpu_error=host_statistics(host,HOST_CPU_LOAD_INFO,(host_info_t)&cpu,&n);
 if(!r.cpu_error) {
  r.user=cpu.cpu_ticks[CPU_STATE_USER];r.system=cpu.cpu_ticks[CPU_STATE_SYSTEM];
  r.idle=cpu.cpu_ticks[CPU_STATE_IDLE];r.nice=cpu.cpu_ticks[CPU_STATE_NICE];
 }
 vm_statistics64_data_t vm={0}; n=HOST_VM_INFO64_COUNT;
 r.memory_error=host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&vm,&n);
 vm_size_t page=0;
 if(!r.memory_error) r.memory_error=host_page_size(host,&page);
 int e=read_sysctl("hw.memsize",&r.total_bytes,sizeof(r.total_bytes));
 if(!r.memory_error) r.memory_error=e;
 if(!r.memory_error) {
  uint64_t active=vm.active_count>vm.purgeable_count?vm.active_count-vm.purgeable_count:0;
  r.used_bytes=(active+(uint64_t)vm.wire_count+vm.compressor_page_count)*(uint64_t)page;
  if(r.used_bytes>r.total_bytes)r.used_bytes=r.total_bytes;
 }
 struct xsw_usage swap={0};
 r.swap_error=read_sysctl("vm.swapusage",&swap,sizeof(swap)); r.swap_bytes=swap.xsu_used;
 r.pressure_error=read_sysctl("kern.memorystatus_vm_pressure_level",&r.pressure,sizeof(r.pressure));
 mach_port_deallocate(mach_task_self(),host);
 return r;
}
int pm_pids(int32_t *pids,int capacity) {
 errno=0; int n=proc_listallpids(pids,capacity*(int)sizeof(int32_t));
 return n<0 ? -(errno?errno:EIO) : n;
}
int pm_process(int32_t pid,PMProcess *r) {
 memset(r,0,sizeof(*r));struct proc_bsdinfo before={0},after={0};
 if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&before,sizeof(before))!=sizeof(before))return errno?errno:ESRCH;
 if(before.pbi_uid!=getuid())return EACCES;
 r->pid=pid;r->parent=before.pbi_ppid;r->uid=before.pbi_uid;
 r->start_sec=before.pbi_start_tvsec;r->start_usec=before.pbi_start_tvusec;
 if(proc_pidpath(pid,r->path,sizeof(r->path))<=0)r->path_error=errno?errno:EIO;
 struct rusage_info_v2 usage={0};
 if(proc_pid_rusage(pid,RUSAGE_INFO_V2,(rusage_info_t*)&usage)!=0)r->metrics_error=errno?errno:EIO;
 else if(UINT64_MAX-usage.ri_user_time<usage.ri_system_time)r->metrics_error=EOVERFLOW;
 else {
  mach_timebase_info_data_t timebase={0};
  if(mach_timebase_info(&timebase)!=KERN_SUCCESS || timebase.denom==0)r->metrics_error=EIO;
  else {
   r->cpu_ns=pm_ticks_to_ns(usage.ri_user_time+usage.ri_system_time,timebase.numer,timebase.denom);
   if(r->cpu_ns==UINT64_MAX)r->metrics_error=EOVERFLOW;
   r->footprint=usage.ri_phys_footprint;
  }
 }
 // Never combine reads made on opposite sides of PID reuse.
 if(proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&after,sizeof(after))!=sizeof(after))return ESRCH;
 if(before.pbi_start_tvsec!=after.pbi_start_tvsec || before.pbi_start_tvusec!=after.pbi_start_tvusec || before.pbi_uid!=after.pbi_uid)return ESRCH;
 return 0;
}

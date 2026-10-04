#ifndef CPRESSURE_H
#define CPRESSURE_H
#include <stdint.h>
typedef struct {
 uint64_t user, system, idle, nice;
 uint64_t used_bytes, total_bytes, swap_bytes;
 int32_t pressure;
 int cpu_error, memory_error, swap_error, pressure_error;
} PMSystem;
typedef struct {
 int32_t pid, parent;
 uint32_t uid;
 uint64_t start_sec, start_usec, cpu_ns, footprint;
 int metrics_error, path_error;
 char path[4096];
} PMProcess;
uint64_t pm_ticks_to_ns(uint64_t ticks, uint32_t numer, uint32_t denom);
PMSystem pm_system(void);
// Return negative errno on failure, otherwise the count. Full capacity means retry.
int pm_pids(int32_t *pids, int capacity);
int pm_process(int32_t pid, PMProcess *result);
#endif

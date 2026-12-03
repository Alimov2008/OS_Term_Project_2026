#include "scheduler.h"
#include "common.h"

double scheduler_calc_effective_priority(const Job *job, struct timespec now) {
    if (!job) return 0.0;
    double wait_sec = (double)(now.tv_sec - job->submit_time.tv_sec) +
                      (double)(now.tv_nsec - job->submit_time.tv_nsec) / 1e9;
    if (wait_sec < 0) wait_sec = 0;
    return (double)job->priority + (wait_sec / (double)AGING_INTERVAL_SEC);
}

int scheduler_compare(const Job *a, const Job *b, struct timespec now) {
    if (!a && !b) return 0;
    if (!a) return -1;
    if (!b) return 1;

    double prio_a = scheduler_calc_effective_priority(a, now);
    double prio_b = scheduler_calc_effective_priority(b, now);

    if (prio_a > prio_b + 1e-6) return 1;
    if (prio_b > prio_a + 1e-6) return -1;

    if (a->submit_time.tv_sec < b->submit_time.tv_sec) return 1;
    if (a->submit_time.tv_sec > b->submit_time.tv_sec) return -1;
    if (a->submit_time.tv_nsec < b->submit_time.tv_nsec) return 1;
    if (a->submit_time.tv_nsec > b->submit_time.tv_nsec) return -1;

    return 0;
}

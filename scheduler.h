#ifndef SCHEDULER_H
#define SCHEDULER_H

#include "job.h"
#include <time.h>


int scheduler_compare(const Job *a, const Job *b, struct timespec now);

double scheduler_calc_effective_priority(const Job *job, struct timespec now);

#endif

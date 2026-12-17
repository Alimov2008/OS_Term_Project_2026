# Remote Job Execution System

SOC 3010 Operating Systems, Term Project 2026, **Team 12**

A client submits shell commands to a server. The server queues them and hands them to workers, which run them and send back the result.

```
client  --TCP-->  server  <--TCP--  worker(s)
                    |
                jobs.log, out/
```

## Team

**Team 12.** **Team leader:** Alimov Muhammadali 

| Component | Owner | Student ID |
|---|---|---|
| Protocol and client | Alimov Muhammadali | U2410025 |
| Scheduler and policy | Nosirov Ziyodulla | U2410171 |
| Worker and limits | Bekzod Dalayev | U2410065 |
| Durability and recovery | Muxamedov Muhammad | U2410150 |
| Operations and report (with testing and load) | Abduraximov Janibek | U2410012 |

Debugging, some fixes and this documentation were prepared with AI assistance (Claude).

## Requirements

- Ubuntu Linux
- `build-essential` (gcc and make)
- `netcat-openbsd`, optional, for test 8

```bash
sudo apt install build-essential netcat-openbsd
```

## Build

```bash
make          # builds ./server, ./worker and ./client
make clean    # removes the programs, jobs.log and out/
```

> **Warning:** `make clean` and `make test` delete `jobs.log` and `out/`, which hold all job history and output.

## Quick start

Run each program in its own terminal, from the project root.

```bash
# Terminal 1
./server 5000

# Terminal 2: connect to the server, run at most 1 job at a time
./worker 127.0.0.1 5000 1

# Terminal 3
./client 127.0.0.1 5000 submit "echo hello" 10    # prints T12-1
./client 127.0.0.1 5000 status T12-1              # T12-1 DONE 0
./client 127.0.0.1 5000 fetch T12-1               # hello
```

## Programs

### Server

```
./server <port>
```

Start it before any worker. It reads and writes `jobs.log` and `out/` in the directory you start it from. Stop it with Ctrl+C or `kill -TERM <pid>`. Connected workers then shut down too.

### Worker

```
./worker <server-host> <server-port> [K]
```

`K` is the number of jobs the worker runs at once (default 1). You can connect several workers to one server. Each job runs with `/bin/sh -c`, so pipes and quotes work as in a terminal.

### Client

```
./client <server-host> <server-port> <verb> ...
```

| Verb | Arguments | What it does |
|---|---|---|
| `submit` | `"<command>" <timeout-seconds> [priority]` | Queues a job and prints its ID. Priority is 0 to 9 (default 0, 9 is highest). |
| `status` | `<id>` | Prints the job's state. |
| `fetch` | `<id>` | Prints the output (stdout and stderr together) of a finished job. |
| `cancel` | `<id>` | Cancels a queued or running job. |

Quote the command so it reaches the client as one argument.

### Job states

| Status line | Meaning |
|---|---|
| `T12-1 QUEUED` | Waiting for a free worker slot |
| `T12-1 RUNNING` | Running on a worker |
| `T12-1 DONE <code>` | Finished with this exit code |
| `T12-1 KILLED TIMEOUT` | Ran longer than its timeout |
| `T12-1 KILLED SIGNAL <n>` | Ended by signal `n` (9 if its worker was stopped) |
| `T12-1 CANCELLED` | Cancelled by a client |
| `T12-1 UNKNOWN` | No job has this ID |

### Client exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Request failed: wrong usage, job not finished (`fetch`), or already finished (`cancel`) |
| 2 | Unknown job ID |
| 3 | Cannot connect to the server |

## Scheduling policy

Priority with aging. A job's effective priority is its priority plus 1 for every 5 seconds it has waited, so low-priority jobs are not starved. The highest effective priority runs first, and ties go to the older job. Running jobs are never preempted.

## Recovery after a server crash

The server records each submission and state change in `jobs.log`, and saves job output in `out/`. To recover:

1. If the old worker is still running, stop it with `kill -TERM <pid>`. It normally exits by itself when the server dies.
2. Start the server again **from the same directory**.
3. Start the worker again.

Finished jobs keep their state and output. Queued jobs stay queued. Jobs that were running start again from the beginning, so a command may run twice. Avoid commands where that would do harm, such as appending to a file. New job IDs continue from the old ones.

## Running on two machines

On the server machine, find its address with `hostname -I`, and allow the port if a firewall is on (`sudo ufw allow 5000/tcp`). On the other machine:

```bash
./worker <server-ip> 5000 2
./client <server-ip> 5000 submit "hostname" 10
```

> **Security:** there is no authentication or encryption. Anyone who can reach the port can run commands on the workers. Use it only on a trusted network.

## Testing

```bash
make test                  # tests 1 to 13
bash tests/test_row13.sh   # crash recovery only
```

Stop any running server and worker first. The tests use port 5000; set another with `PORT=6000 make test`.

## Known limitations

- A command containing a newline is accepted but not saved in `jobs.log`, so it is lost if the server restarts.
- Very long commands (around 4,000 characters or more) are cut off. Put them in a script and submit the script.
- If a worker is killed with `kill -9` or loses its connection, its jobs can stay `RUNNING`. Restart the server to queue them again.
- Workers do not reconnect. Start them again after the server.
- The server holds at most 2,048 jobs, including those reloaded from `jobs.log`, and accepts at most 32 worker connections per run.
- Job output is limited to about 1 MiB.

## Troubleshooting

| Problem | What to do |
|---|---|
| `Failed to listen on port 5000` | Another process is using the port. Stop it or choose another port. |
| `client: cannot connect` | Check that the server is running and the host and port are right. |
| A job stays `QUEUED` | Check that a worker is running and has a free slot. |

## Project layout

```
include/       shared headers
src/server/    job table, scheduler thread, journal replay
src/worker/    job execution, timeouts, output capture
src/client/    command-line client
src/shared/    networking, protocol helpers, scheduling policy
src/journal.h  course-provided journal
tests/         test scripts
```

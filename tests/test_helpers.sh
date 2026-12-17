
#!/bin/bash

# Shared helpers for the OS project test suite.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR" || exit 1

PORT="${PORT:-5000}"
HOST="${HOST:-127.0.0.1}"
CLIENT="./client"

SERVER_PID=""
WORKER_PID=""
LOGS=""

# --------------------------------------------------
# Client helpers
# --------------------------------------------------

client() {
    "$CLIENT" "$HOST" "$PORT" "$@"
}

submit_job() {
    local output

    output=$(client submit "$1" "$2" "${3:-0}") || return 1

    output=$(printf '%s\n' "$output" | head -n 1)

    if [[ ! "$output" =~ ^T12-[0-9]+$ ]]; then
        echo "Invalid job ID returned: $output" >&2
        return 1
    fi

    printf '%s\n' "$output"
}

get_status() {
    client status "$1" 2>/dev/null | head -n 1
}

get_output() {
    client fetch "$1" 2>/dev/null
}

# --------------------------------------------------
# Polling helpers
# --------------------------------------------------

wait_for_status() {
    local id="$1"
    local expected="$2"
    local timeout="${3:-15}"

    local attempts=$((timeout * 5))
    local status=""

    for ((i=0; i<attempts; i++)); do
        status=$(get_status "$id")

        if [[ "$status" == "$expected" ]]; then
            return 0
        fi

        sleep 0.2
    done

    echo "TIMEOUT: $id did not reach expected state." >&2
    echo "Expected: $expected" >&2
    echo "Actual:   $status" >&2

    return 1
}

wait_for_running() {
    local id="$1"
    local timeout="${2:-10}"

    local attempts=$((timeout * 5))

    for ((i=0; i<attempts; i++)); do
        local status
        status=$(get_status "$id")

        [[ "$status" == "$id RUNNING" ]] && return 0

        sleep 0.2
    done

    echo "TIMEOUT: Job $id never reached RUNNING." >&2
    return 1
}

wait_for_server_log() {
    local logfile="$1"
    local expected="$2"
    local timeout="${3:-10}"

    local attempts=$((timeout * 10))

    for ((i=0; i<attempts; i++)); do
        if grep -Fq "$expected" "$logfile" 2>/dev/null; then
            return 0
        fi

        if [[ -n "$SERVER_PID" ]] && ! kill -0 "$SERVER_PID" 2>/dev/null; then
            echo "Server exited unexpectedly." >&2
            return 1
        fi

        sleep 0.1
    done

    echo "TIMEOUT waiting for log: $expected" >&2
    return 1
}

# --------------------------------------------------
# Process management
# --------------------------------------------------

start_server() {
    local logfile="${1:-$LOGS/server.log}"

    ./server "$PORT" > "$logfile" 2>&1 &
    SERVER_PID=$!

    wait_for_server_log "$logfile" \
        "server: listening on port $PORT" 10
}

start_worker() {
    local logfile="${1:-$LOGS/worker.log}"
    local concurrency="${2:-1}"

    ./worker "$HOST" "$PORT" "$concurrency" > "$logfile" 2>&1 &
    WORKER_PID=$!

    local attempts=100

    for ((i=0; i<attempts; i++)); do
        if grep -Fq "worker: connected to $HOST:$PORT, K=$concurrency" \
            "$logfile" 2>/dev/null; then
            return 0
        fi

        if ! kill -0 "$WORKER_PID" 2>/dev/null; then
            echo "Worker exited unexpectedly." >&2
            return 1
        fi

        sleep 0.1
    done

    echo "TIMEOUT waiting for worker startup." >&2
    return 1
}

stop_worker() {
    if [[ -n "$WORKER_PID" ]]; then
        kill -TERM "$WORKER_PID" 2>/dev/null || true

        for ((i=0; i<30; i++)); do
            if ! kill -0 "$WORKER_PID" 2>/dev/null; then
                wait "$WORKER_PID" 2>/dev/null || true
                WORKER_PID=""
                return 0
            fi
            sleep 0.1
        done

        kill -KILL "$WORKER_PID" 2>/dev/null || true
        wait "$WORKER_PID" 2>/dev/null || true
        WORKER_PID=""
    fi
}

stop_server() {
    if [[ -n "$SERVER_PID" ]]; then
        kill -TERM "$SERVER_PID" 2>/dev/null || true

        for ((i=0; i<40; i++)); do
            if ! kill -0 "$SERVER_PID" 2>/dev/null; then
                wait "$SERVER_PID" 2>/dev/null || true
                SERVER_PID=""
                return 0
            fi
            sleep 0.1
        done

        kill -KILL "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
        SERVER_PID=""
    fi
}

cleanup() {
    stop_worker
    stop_server

    if [[ -n "$LOGS" ]]; then
        if [[ "${KEEP_LOGS:-0}" == "1" ]]; then
            echo "Logs preserved at: $LOGS"
        else
            rm -rf "$LOGS"
        fi
    fi
}

# --------------------------------------------------
# Assertions
# --------------------------------------------------

assert_equal() {
    local actual="$1"
    local expected="$2"
    local description="$3"

    if [[ "$actual" == "$expected" ]]; then
        return 0
    fi

    echo "ASSERTION FAILED: $description" >&2
    echo "Expected: [$expected]" >&2
    echo "Actual:   [$actual]" >&2

    return 1
}

assert_job_id() {
    [[ "$1" =~ ^T12-[0-9]+$ ]]
}

count_fd() {
    local pid="$1"

    if [[ -d "/proc/$pid/fd" ]]; then
        find "/proc/$pid/fd" -mindepth 1 -maxdepth 1 \
            2>/dev/null | wc -l
    else
        echo 0
    fi
}

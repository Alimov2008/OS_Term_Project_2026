set -o pipefail

source "$(dirname "$0")/test_helpers.sh"

LOGS=$(mktemp -d)
KEEP_LOGS=0

PASS=0
FAIL=0
SKIP=0

trap cleanup EXIT INT TERM

# --------------------------------------------------
# Test reporting
# --------------------------------------------------

result() {
    local number="$1"
    local description="$2"
    local status="$3"

    case "$status" in
        0)
            echo "PASS row $number - $description"
            PASS=$((PASS + 1))
            ;;
        2)
            echo "SKIP row $number - $description"
            SKIP=$((SKIP + 1))
            ;;
        *)
            echo "FAIL row $number - $description"
            FAIL=$((FAIL + 1))
            ;;
    esac
}

# --------------------------------------------------
# Build
# --------------------------------------------------

echo "========================================"
echo " Building OS project"
echo "========================================"

if ! make > "$LOGS/make.log" 2>&1; then
    echo "BUILD FAILED"
    cat "$LOGS/make.log"
    exit 1
fi

for executable in server worker client; do
    if [[ ! -x "./$executable" ]]; then
        echo "Missing executable: $executable"
        exit 1
    fi
done

rm -f jobs.log
rm -rf out

echo
echo "Starting server and worker..."

if ! start_server "$LOGS/server.log"; then
    echo "Server startup failed."
    cat "$LOGS/server.log"
    exit 1
fi

if ! start_worker "$LOGS/worker.log" 1; then
    echo "Worker startup failed."
    cat "$LOGS/worker.log"
    exit 1
fi

# ==================================================
# TEST 1: Startup
# ==================================================

ok=1

grep -Fq "server: listening on port $PORT" \
    "$LOGS/server.log" || ok=0

grep -Fq "worker: connected to $HOST:$PORT, K=1" \
    "$LOGS/worker.log" || ok=0

result 1 "Server and worker startup" "$((1-ok))"

# ==================================================
# TEST 2: Basic submission and output
# ==================================================

ok=1

ID=$(submit_job "echo hello" 10) || ok=0

if [[ "$ok" -eq 1 ]]; then
    wait_for_status "$ID" "$ID DONE 0" 15 || ok=0

    STATUS=$(get_status "$ID")
    OUTPUT=$(get_output "$ID")

    [[ "$STATUS" == "$ID DONE 0" ]] || ok=0
    [[ "$OUTPUT" == "hello" ]] || ok=0
fi

result 2 "Basic job submission and output" "$((1-ok))"

# ==================================================
# TEST 3: Exit codes and error output
# ==================================================

ok=1

ID1=$(submit_job "exit 3" 10) || ok=0
ID2=$(submit_job "ls /nonexistent" 10) || ok=0

if [[ "$ok" -eq 1 ]]; then
    wait_for_status "$ID1" "$ID1 DONE 3" 15 || ok=0
    wait_for_status "$ID2" "$ID2 DONE 2" 15 || ok=0

    OUTPUT=$(get_output "$ID2")

    [[ "$OUTPUT" == *"No such file"* ]] || ok=0
fi

result 3 "Exit codes and error output" "$((1-ok))"

# ==================================================
# TEST 4: Job timeout
# ==================================================

ok=1

ID=$(submit_job "sleep 100" 2) || ok=0

if [[ "$ok" -eq 1 ]]; then
    wait_for_status "$ID" "$ID KILLED TIMEOUT" 12 || ok=0
fi

result 4 "Job timeout" "$((1-ok))"

# ==================================================
# TEST 5: Job cancellation
# ==================================================

ok=1

ID=$(submit_job "sleep 30" 60) || ok=0

if [[ "$ok" -eq 1 ]]; then
    wait_for_running "$ID" 10 || ok=0

    if [[ "$ok" -eq 1 ]]; then
        CANCEL_RESULT=$(client cancel "$ID" 2>/dev/null | head -n 1)

        [[ "$CANCEL_RESULT" == "$ID CANCELLED" ]] || ok=0

        wait_for_status "$ID" "$ID CANCELLED" 5 || ok=0
    fi
fi

result 5 "Job cancellation" "$((1-ok))"

# ==================================================
# TEST 6: Worker concurrency limit K=1
# ==================================================

ok=1

A=$(submit_job "sleep 3" 15) || ok=0
B=$(submit_job "sleep 3" 15) || ok=0
D=$(submit_job "sleep 3" 15) || ok=0

if [[ "$ok" -eq 1 ]]; then
    MAX_RUNNING=0
    ALL_DONE=0

    for ((i=0; i<200; i++)); do
        RUNNING=0

        for ID in "$A" "$B" "$D"; do
            STATUS=$(get_status "$ID")

            [[ "$STATUS" == "$ID RUNNING" ]] && \
                RUNNING=$((RUNNING + 1))
        done

        if [[ "$RUNNING" -gt "$MAX_RUNNING" ]]; then
            MAX_RUNNING=$RUNNING
        fi

        if [[ "$MAX_RUNNING" -gt 1 ]]; then
            ok=0
        fi

        DONE=0

        for ID in "$A" "$B" "$D"; do
            STATUS=$(get_status "$ID")

            [[ "$STATUS" == "$ID DONE 0" ]] && \
                DONE=$((DONE + 1))
        done

        if [[ "$DONE" -eq 3 ]]; then
            ALL_DONE=1
            break
        fi

        sleep 0.1
    done

    [[ "$ALL_DONE" -eq 1 ]] || ok=0
    [[ "$MAX_RUNNING" -le 1 ]] || ok=0
fi

result 6 "Worker concurrency limit K=1" "$((1-ok))"

# ==================================================
# TEST 7: Concurrent client submissions
# ==================================================

ok=1
PIDS=()

for i in $(seq 1 8); do
    (
        submit_job "sleep 1" 15 > "$LOGS/id$i"
    ) &
    PIDS+=("$!")
done

for PID in "${PIDS[@]}"; do
    wait "$PID" || ok=0
done

IDS=()

for i in $(seq 1 8); do
    ID=$(cat "$LOGS/id$i")

    assert_job_id "$ID" || ok=0
    IDS+=("$ID")
done

UNIQUE=$(printf '%s\n' "${IDS[@]}" | sort -u | wc -l)
[[ "$UNIQUE" -eq 8 ]] || ok=0

for ID in "${IDS[@]}"; do
    wait_for_status "$ID" "$ID DONE 0" 30 || ok=0
done

result 7 "Concurrent client submissions" "$((1-ok))"

# ==================================================
# TEST 8: Idle client connection
# ==================================================

ok=1

if ! command -v nc >/dev/null 2>&1; then
    result 8 "Idle client connection (requires nc)" 2
else
    sleep 15 | nc "$HOST" "$PORT" > /dev/null &
    NC_PID=$!

    sleep 0.5

    ID=$(submit_job "echo x" 10) || ok=0

    if [[ "$ok" -eq 1 ]]; then
        wait_for_status "$ID" "$ID DONE 0" 15 || ok=0
    fi

    kill "$NC_PID" 2>/dev/null || true
    wait "$NC_PID" 2>/dev/null || true

    result 8 "Idle client connection" "$((1-ok))"
fi

# ==================================================
# TEST 9: Unknown job ID
# ==================================================

ok=1

OUT=$(client status T12-99999 2>/dev/null)
CODE=$?

[[ "$OUT" == "T12-99999 UNKNOWN" ]] || ok=0
[[ "$CODE" -eq 2 ]] || ok=0

result 9 "Unknown job ID" "$((1-ok))"

# ==================================================
# TEST 10: Zombie processes
# ==================================================

ok=1

if ps -o stat= --ppid "$WORKER_PID" 2>/dev/null |
    grep -q "^Z"; then
    ok=0
fi

if ps -o stat= --ppid "$SERVER_PID" 2>/dev/null |
    grep -q "^Z"; then
    ok=0
fi

result 10 "Zombie process detection" "$((1-ok))"

# ==================================================
# TEST 11: File descriptor leaks
# ==================================================

ok=1

sleep 1

SERVER_BEFORE=$(count_fd "$SERVER_PID")
WORKER_BEFORE=$(count_fd "$WORKER_PID")

IDS=()

for i in $(seq 1 100); do
    ID=$(submit_job "echo hi" 10) || {
        ok=0
        continue
    }

    IDS+=("$ID")
done

for ID in "${IDS[@]}"; do
    wait_for_status "$ID" "$ID DONE 0" 30 || ok=0
done

sleep 1

SERVER_AFTER=$(count_fd "$SERVER_PID")
WORKER_AFTER=$(count_fd "$WORKER_PID")

echo "Server FDs: $SERVER_BEFORE -> $SERVER_AFTER"
echo "Worker FDs: $WORKER_BEFORE -> $WORKER_AFTER"

[[ "$SERVER_BEFORE" -eq "$SERVER_AFTER" ]] || ok=0
[[ "$WORKER_BEFORE" -eq "$WORKER_AFTER" ]] || ok=0

result 11 "File descriptor leak detection" "$((1-ok))"

# ==================================================
# TEST 12: Worker termination and server restart
# ==================================================

ok=1

ID=$(submit_job "sleep 30" 60) || ok=0

if [[ "$ok" -eq 1 ]]; then
    wait_for_running "$ID" 10 || ok=0
fi

if [[ "$ok" -eq 1 ]]; then
    kill -TERM "$WORKER_PID" 2>/dev/null || ok=0

    for ((i=0; i<50; i++)); do
        if ! kill -0 "$WORKER_PID" 2>/dev/null; then
            break
        fi
        sleep 0.1
    done

    wait "$WORKER_PID" 2>/dev/null || true
    WORKER_PID=""

    wait_for_status "$ID" "$ID KILLED SIGNAL 9" 12 || ok=0

    kill -0 "$WORKER_PID" 2>/dev/null && ok=0
fi

stop_server

if ! start_server "$LOGS/server2.log"; then
    ok=0
fi

if [[ "$ok" -eq 1 ]]; then
    NEW_ID=$(submit_job "echo restart" 10) || ok=0

    if [[ "$ok" -eq 1 ]]; then
        [[ "$NEW_ID" =~ ^T12-[0-9]+$ ]] || ok=0
    fi
fi

result 12 "Worker termination and server restart" "$((1-ok))"

# ==================================================
# TEST 13: Crash recovery
# ==================================================

echo
echo "Running crash recovery tests..."

stop_worker
stop_server

if bash tests/test_row13.sh; then
    PASS=$((PASS + 1))
else
    FAIL=$((FAIL + 1))
fi

# ==================================================
# Final report
# ==================================================

echo
echo "========================================"
echo " TEST SUMMARY"
echo "========================================"

echo "Passed:  $PASS"
echo "Failed:  $FAIL"
echo "Skipped: $SKIP"

if [[ "$FAIL" -eq 0 ]]; then
    echo
    echo "ALL TESTS PASSED"
    exit 0
else
    echo
    echo "SOME TESTS FAILED"

    KEEP_LOGS=1
    echo "Inspect logs in: $LOGS"

    exit 1
fi

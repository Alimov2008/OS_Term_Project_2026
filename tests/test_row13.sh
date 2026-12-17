set -o pipefail

source "$(dirname "$0")/test_helpers.sh"

LOGS=$(mktemp -d)
KEEP_LOGS=0

ok=1

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fail() {
    echo "FAIL row 13: $1" >&2
    ok=0
}

echo
echo "========================================"
echo " ROW 13 - CRASH RECOVERY"
echo "========================================"


if ! make > "$LOGS/make.log" 2>&1; then
    cat "$LOGS/make.log"
    fail "Compilation failed"
    exit 1
fi

rm -f jobs.log
rm -rf out


if ! start_server "$LOGS/server.log"; then
    fail "Initial server startup failed"
    cat "$LOGS/server.log"
    exit 1
fi

if ! start_worker "$LOGS/worker.log" 1; then
    fail "Initial worker startup failed"
    cat "$LOGS/worker.log"
    exit 1
fi


echo
echo "[1/5] Creating completed job..."

A=$(submit_job "echo a" 10) || {
    fail "Could not submit job A"
    exit 1
}

if ! wait_for_status "$A" "$A DONE 0" 10; then
    fail "Job A did not complete"
fi


echo "[2/5] Creating running job..."

B=$(submit_job "sleep 4" 20) || {
    fail "Could not submit job B"
    exit 1
}

if ! wait_for_running "$B" 10; then
    fail "Job B never entered RUNNING state"
fi


echo "[3/5] Creating queued job..."

C=$(submit_job "echo c" 10) || {
    fail "Could not submit job C"
    exit 1
}


if ! wait_for_status "$C" "$C QUEUED" 5; then
    fail "Job C was not QUEUED before crash"
fi


echo
echo "Pre-crash state verification:"

SA=$(get_status "$A")
SB=$(get_status "$B")
SC=$(get_status "$C")

echo "A: $SA"
echo "B: $SB"
echo "C: $SC"

[[ "$SA" == "$A DONE 0" ]] || fail "A is not DONE"
[[ "$SB" == "$B RUNNING" ]] || fail "B is not RUNNING"
[[ "$SC" == "$C QUEUED" ]] || fail "C is not QUEUED"

if [[ "$ok" -ne 1 ]]; then
    echo "Cannot continue: pre-crash conditions were not satisfied."
    exit 1
fi

echo
echo "[4/5] Crashing server..."

kill -KILL "$SERVER_PID" 2>/dev/null || true
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

# Stop old worker after the server crash.

stop_worker

echo "Old server and worker stopped."

echo "Restarting server..."

if ! start_server "$LOGS/server2.log"; then
    fail "Server failed to restart"
    cat "$LOGS/server2.log"
    exit 1
fi

echo "Restarting worker..."

if ! start_worker "$LOGS/worker2.log" 1; then
    fail "Worker failed to reconnect"
    cat "$LOGS/worker2.log"
    exit 1
fi


echo
echo "Waiting for recovered jobs..."

wait_for_status "$A" "$A DONE 0" 10 || \
    fail "Completed job A was not recovered correctly"

wait_for_status "$B" "$B DONE 0" 20 || \
    fail "Running job B was not recovered and completed"

wait_for_status "$C" "$C DONE 0" 20 || \
    fail "Queued job C was not recovered and completed"


echo
echo "Checking recovered output..."

OUTPUT_A=$(get_output "$A")
OUTPUT_C=$(get_output "$C")

[[ "$OUTPUT_A" == "a" ]] || \
    fail "Job A output was lost or corrupted"

[[ "$OUTPUT_C" == "c" ]] || \
    fail "Job C output was lost or corrupted"


echo
echo "Checking new job ID generation..."

D=$(submit_job "echo d" 10) || {
    fail "Could not submit new job after recovery"
    exit 1
}

assert_job_id "$D" || fail "New job ID has invalid format"

for OLD_ID in "$A" "$B" "$C"; do
    [[ "$D" != "$OLD_ID" ]] || \
        fail "New job ID was reused: $D"
done

wait_for_status "$D" "$D DONE 0" 10 || \
    fail "New job did not execute after recovery"

OUTPUT_D=$(get_output "$D")

[[ "$OUTPUT_D" == "d" ]] || \
    fail "New job output is incorrect"


echo

if [[ "$ok" -eq 1 ]]; then
    echo "PASS row 13 - Server crash recovery"
    exit 0
else
    echo "FAIL row 13 - Server crash recovery"

    echo
    echo "Server logs:"
    cat "$LOGS/server.log" 2>/dev/null
    cat "$LOGS/server2.log" 2>/dev/null

    echo
    echo "Worker logs:"
    cat "$LOGS/worker.log" 2>/dev/null
    cat "$LOGS/worker2.log" 2>/dev/null

    KEEP_LOGS=1
    exit 1
fi

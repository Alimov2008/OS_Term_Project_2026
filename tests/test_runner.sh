#!/bin/bash

cd "$(dirname "$0")/.."

C="./client 127.0.0.1 5000"
LOGS=$(mktemp -d)
PASS=0
FAIL=0

result() {
    if [ $ok -eq 1 ]; then
        echo "PASS row $1"
        PASS=$((PASS+1))
    else
        echo "FAIL row $1"
        FAIL=$((FAIL+1))
    fi
}

first_line() {
    head -n 1
}

count_fd() {
    ls /proc/$1/fd | wc -l
}

ok=1
make > $LOGS/make.log 2>&1 || ok=0
[ -x ./server ] || ok=0
[ -x ./worker ] || ok=0
[ -x ./client ] || ok=0
rm -f jobs.log
rm -rf out
./server 5000 > $LOGS/server.log 2>&1 &
SERVER_PID=$!
sleep 1
./worker 127.0.0.1 5000 1 > $LOGS/worker.log 2>&1 &
WORKER_PID=$!
sleep 1
grep -q "server: listening on port 5000" $LOGS/server.log || ok=0
grep -q "worker: connected to 127.0.0.1:5000, K=1" $LOGS/worker.log || ok=0
result 1

ok=1
ID=$($C submit "echo hello" 10 | first_line)
sleep 2
S=$($C status $ID | first_line)
F=$($C fetch $ID | first_line)
echo "$ID" | grep -q "^T12-[0-9]*$" || ok=0
[ "$S" = "$ID DONE 0" ] || ok=0
[ "$F" = "hello" ] || ok=0
result 2

ok=1
ID1=$($C submit "exit 3" 10 | first_line)
ID2=$($C submit "ls /nonexistent" 10 | first_line)
sleep 3
S1=$($C status $ID1 | first_line)
S2=$($C status $ID2 | first_line)
$C fetch $ID2 | grep -q "No such file" || ok=0
[ "$S1" = "$ID1 DONE 3" ] || ok=0
[ "$S2" = "$ID2 DONE 2" ] || ok=0
result 3

ok=1
ID=$($C submit "sleep 100" 2 | first_line)
sleep 4
S=$($C status $ID | first_line)
[ "$S" = "$ID KILLED TIMEOUT" ] || ok=0
pgrep -xf "sleep 100" > /dev/null && ok=0
result 4

ok=1
ID=$($C submit "sleep 30" 60 | first_line)
sleep 1
S1=$($C status $ID | first_line)
CA=$($C cancel $ID | first_line)
S2=$($C status $ID | first_line)
[ "$S1" = "$ID RUNNING" ] || ok=0
[ "$CA" = "$ID CANCELLED" ] || ok=0
[ "$S2" = "$ID CANCELLED" ] || ok=0
pgrep -xf "sleep 30" > /dev/null && ok=0
result 5

ok=1
A=$($C submit "sleep 3" 10 | first_line)
B=$($C submit "sleep 3" 10 | first_line)
D=$($C submit "sleep 3" 10 | first_line)
i=0
while [ $i -lt 24 ]; do
    N=$(pgrep -xfc "sleep 3")
    [ $N -gt 1 ] && ok=0
    SA=$($C status $A | first_line)
    SB=$($C status $B | first_line)
    SD=$($C status $D | first_line)
    if [ "$SA" = "$A DONE 0" ] && [ "$SB" = "$B DONE 0" ] && [ "$SD" = "$D DONE 0" ]; then
        break
    fi
    sleep 0.5
    i=$((i+1))
done
SA=$($C status $A | first_line)
SB=$($C status $B | first_line)
SD=$($C status $D | first_line)
[ "$SA" = "$A DONE 0" ] || ok=0
[ "$SB" = "$B DONE 0" ] || ok=0
[ "$SD" = "$D DONE 0" ] || ok=0
result 6

ok=1
PIDS=""
for i in 1 2 3 4 5 6 7 8; do
    $C submit "sleep 2" 10 | first_line > $LOGS/id$i &
    PIDS="$PIDS $!"
done
sleep 2
wait $PIDS
for i in 1 2 3 4 5 6 7 8; do
    grep -q "^T12-[0-9]*$" $LOGS/id$i || ok=0
done
UNIQUE=$(cat $LOGS/id* | sort -u | wc -l)
[ $UNIQUE -eq 8 ] || ok=0
i=0
while [ $i -lt 50 ]; do
    DONE=0
    for n in 1 2 3 4 5 6 7 8; do
        ID=$(cat $LOGS/id$n)
        S=$($C status $ID | first_line)
        [ "$S" = "$ID DONE 0" ] && DONE=$((DONE+1))
    done
    [ $DONE -eq 8 ] && break
    sleep 0.5
    i=$((i+1))
done
[ $DONE -eq 8 ] || ok=0
result 7

ok=1
sleep 20 | nc 127.0.0.1 5000 > /dev/null &
NC_PID=$!
sleep 1
ID=$(timeout 2 $C submit "echo x" 10 | first_line)
echo "$ID" | grep -q "^T12-[0-9]*$" || ok=0
kill $NC_PID 2> /dev/null
result 8

ok=1
OUT=$($C status T12-99999 | first_line)
$C status T12-99999 > /dev/null
CODE=$?
[ "$OUT" = "T12-99999 UNKNOWN" ] || ok=0
[ $CODE -eq 2 ] || ok=0
result 9

ok=1
ps -o stat= --ppid $WORKER_PID | grep -q "^Z" && ok=0
ps -o stat= --ppid $SERVER_PID | grep -q "^Z" && ok=0
result 10

ok=1
sleep 3
SERVER_BEFORE=$(count_fd $SERVER_PID)
WORKER_BEFORE=$(count_fd $WORKER_PID)
for i in $(seq 1 100); do
    LAST=$($C submit "echo hi" 10 | first_line)
done
i=0
while [ $i -lt 120 ]; do
    S=$($C status $LAST | first_line)
    [ "$S" = "$LAST DONE 0" ] && break
    sleep 0.5
    i=$((i+1))
done
sleep 1
SERVER_AFTER=$(count_fd $SERVER_PID)
WORKER_AFTER=$(count_fd $WORKER_PID)
[ $SERVER_BEFORE -eq $SERVER_AFTER ] || ok=0
[ $WORKER_BEFORE -eq $WORKER_AFTER ] || ok=0
result 11

ok=1
ID=$($C submit "sleep 30" 60 | first_line)
sleep 1
kill -TERM $WORKER_PID
sleep 4
S=$($C status $ID | first_line)
[ "$S" = "$ID KILLED SIGNAL 9" ] || ok=0
pgrep -xf "sleep 30" > /dev/null && ok=0
kill -0 $WORKER_PID 2> /dev/null && ok=0
kill -TERM $SERVER_PID
sleep 4
kill -0 $SERVER_PID 2> /dev/null && ok=0
./server 5000 > $LOGS/server2.log 2>&1 &
NEW_SERVER_PID=$!
sleep 1
kill -0 $NEW_SERVER_PID 2> /dev/null || ok=0
grep -q "Address already in use" $LOGS/server2.log && ok=0
result 12

kill $NEW_SERVER_PID 2> /dev/null
kill $SERVER_PID 2> /dev/null
kill $WORKER_PID 2> /dev/null
wait $NEW_SERVER_PID 2> /dev/null
rm -rf $LOGS

if bash tests/test_row13.sh; then
    PASS=$((PASS+1))
else
    FAIL=$((FAIL+1))
fi

echo "passed: $PASS failed: $FAIL"
[ $FAIL -eq 0 ]

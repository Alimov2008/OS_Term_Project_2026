#!/bin/bash

cd "$(dirname "$0")/.."

C="./client 127.0.0.1 5000"
LOGS=$(mktemp -d)
ok=1

make > $LOGS/make.log 2>&1 || ok=0
rm -f jobs.log
rm -rf out

./server 5000 > $LOGS/server.log 2>&1 &
SERVER_PID=$!
sleep 1
./worker 127.0.0.1 5000 1 > $LOGS/worker.log 2>&1 &
WORKER_PID=$!
sleep 1

A=$($C submit "echo a" 10 | head -n 1)
sleep 2
B=$($C submit "sleep 4" 20 | head -n 1)
D_C=$($C submit "echo c" 10 | head -n 1)
sleep 1

# crash the server, then stop the worker
kill -9 $SERVER_PID
kill -TERM $WORKER_PID
wait $SERVER_PID $WORKER_PID 2> /dev/null

./server 5000 > $LOGS/server2.log 2>&1 &
SERVER_PID=$!
sleep 1
./worker 127.0.0.1 5000 1 > $LOGS/worker2.log 2>&1 &
WORKER_PID=$!
sleep 12

[ "$($C status $A | head -n 1)" = "$A DONE 0" ] || ok=0
[ "$($C status $B | head -n 1)" = "$B DONE 0" ] || ok=0
[ "$($C status $D_C | head -n 1)" = "$D_C DONE 0" ] || ok=0
[ "$($C fetch $A | head -n 1)" = "a" ] || ok=0
[ "$($C fetch $D_C | head -n 1)" = "c" ] || ok=0

D=$($C submit "echo d" 10 | head -n 1)
echo "$D" | grep -q "^T12-[0-9]*$" || ok=0
[ "$D" != "$A" ] && [ "$D" != "$B" ] && [ "$D" != "$D_C" ] || ok=0

kill -TERM $WORKER_PID $SERVER_PID 2> /dev/null
wait $WORKER_PID $SERVER_PID 2> /dev/null
rm -rf $LOGS

if [ $ok -eq 1 ]; then
    echo "PASS row 13"
else
    echo "FAIL row 13"
    exit 1
fi

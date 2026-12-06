#!/bin/sh
ulimit -c unlimited 2>/dev/null
grep -E '^(oom_kill|pgfault)' /proc/vmstat > /userdisk/dbg2.out 2>&1
cd /userdisk/PenPlayer
rm -f core core.*
./run.sh >> /userdisk/wp2.log 2>&1 &
app=$!
echo "app=$app" >> /userdisk/dbg2.out
i=0
while [ $i -lt 40 ]; do
  sleep 2
  i=$((i+1))
  if [ ! -d /proc/$app ]; then
    echo "died after $((i*2))s" >> /userdisk/dbg2.out
    break
  fi
done
{
  echo '--- alive at end ---'
  if [ -d /proc/$app ]; then echo yes; else echo no; fi
  echo '--- oom_kill ---'
  grep oom_kill /proc/vmstat
  echo '--- mem ---'
  free -m
  echo '--- cores ---'
  ls -l /userdisk/PenPlayer/core* 2>/dev/null
  echo '--- app log tail ---'
  tail -n 10 /userdisk/PenPlayer/penplayer.log
  echo '--- stderr tail ---'
  tail -n 15 /userdisk/wp2.log
} >> /userdisk/dbg2.out 2>&1

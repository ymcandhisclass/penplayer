#!/bin/sh
cd /userdisk/PenPlayer
export WAYLAND_DEBUG=1
exec ./run.sh > /userdisk/wp.log 2>&1

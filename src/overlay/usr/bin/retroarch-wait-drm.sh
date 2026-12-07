#!/bin/sh
i=0
while [ "$i" -lt 300 ]; do
  if [ -e /dev/dri/renderD128 ] && \
     grep -qs "DRIVER=sun4i-drm" /sys/class/drm/card*/device/uevent && \
     grep -qs "DRIVER=lima" /sys/class/drm/renderD*/device/uevent; then
    exit 0
  fi
  usleep 50000
  i=$((i + 1))
done
exit 0

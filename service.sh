#!/system/bin/sh
# Disable Android's face-down screen-off behavior after boot.
# The setting is applied in memory; removing this module and rebooting restores stock behavior.

MODDIR=${0%/*}
LOG="$MODDIR/face_down.log"

# Wait until Android has finished booting.
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
  sleep 1
  i=$((i + 1))
done

# Retry briefly in case the power service is not ready yet.
i=0
while [ "$i" -lt 30 ]; do
  if cmd power set-face-down-detector false >/dev/null 2>&1; then
    if dumpsys power 2>/dev/null | grep -q 'mEnabledOverride=false'; then
      echo "$(date): face-down detector disabled" >> "$LOG"
      exit 0
    fi
  fi
  sleep 2
  i=$((i + 1))
done

echo "$(date): failed to disable face-down detector" >> "$LOG"
exit 1

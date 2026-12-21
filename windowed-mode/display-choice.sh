#!/bin/sh
# Shows the launch window (display-choice.js), remembers what was selected, also after
# Cancel, and prints one line for launch-runtime:
#   cancel | fullscreen|SCANLINES | WIDTHxHEIGHT SCALE|SCANLINES
# for example "800x600 2|light". SCANLINES is off, light, smooth, accurate, medium or strong.
# Usage: display-choice.sh SETTINGS_FILE
settings=$1

# The choices the first time; the settings file replaces them with the remembered ones.
mode=fullscreen
size=1024x768
scales='640x480 1,800x600 1,1024x768 1'  # each resolution has its own multiplier
scanlines=off
style=light  # kept while scanlines are off

# Reads KEY=VALUE lines and ignores any that are not valid.
read_choices() {
  while read -r line; do
    value=${line#*=}
    case "$line" in
      mode=fullscreen|mode=windowed) mode=$value ;;
      size=640x480|size=800x600|size=1024x768) size=$value ;;
      scales=640x480\ [1-4],800x600\ [1-4],1024x768\ [1-4]) scales=$value ;;
      scanlines=off|scanlines=on) scanlines=$value ;;
      style=light|style=smooth|style=accurate|style=medium|style=strong) style=$value ;;
    esac
  done
}
print_choices() {
  printf '%s\n' "mode=$mode" "size=$size" "scales=$scales" "scanlines=$scanlines" "style=$style"
}

if [ -f "$settings" ]; then read_choices < "$settings"; fi

# The window gets the choices as arguments and prints the new ones the same way, after a
# first line "play" or "cancel". If it cannot be shown, play with the last choices.
answer=$(/usr/bin/osascript -l JavaScript "${0%.sh}.js" "app=${0%/Contents/*}" \
  "mode=$mode" "size=$size" "scales=$scales" "scanlines=$scanlines" "style=$style") || answer=play
read_choices <<END
$answer
END
print_choices > "$settings"

if [ "$scanlines" = on ]; then look=$style; else look=off; fi
case "$answer" in
  cancel*) echo cancel; exit ;;
esac
if [ "$mode" = fullscreen ]; then
  echo "fullscreen|$look"
else
  scale=${scales#*"$size "}  # "800x600 2,1024x768 1" becomes "2,1024x768 1"
  echo "$size ${scale%%,*}|$look"
fi

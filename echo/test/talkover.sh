#!/usr/bin/env bash
cd "$(dirname "$0")"
S=alsa_output.usb-Apple_Inc._Studio_Display_XDR_00008150-001C25DC36C0401C-02.analog-stereo
P=alsa_output.pci-0000_00_1f.3-platform-sof_sdw.HiFi__Speaker__sink
M=$(mic-mode chosen)
tag=$(printf %s "$P" | md5sum | cut -c1-8)
systemctl --user stop screen-audio
declare -A before
for sink in $S $P; do
  before[$sink]=$(pactl get-sink-volume $sink | grep -o '[0-9]*%' | head -1 | tr -d %)
  [ "${before[$sink]}" -le 50 ] || pactl set-sink-volume $sink 50%
done
media-hold pause talkover
(timeout $((${2:-45} + 25)) pw-record --target mic.processed --channels 1 --rate 48000 warm.wav &)
sleep 2
mic-mode wire
sleep 1
for side in FL FR; do pw-link -d bridge.$tag:output_$side mic.echo.reference:input_$side 2>/dev/null; pw-link -d $P:monitor_$side mic.echo.reference:input_$side 2>/dev/null; done
(pw-play --target $S far-long.wav &)
sleep ${2:-45}
(timeout 11 pw-record -P '{ stream.capture.sink = true }' --target $S --channels 1 --rate 48000 ref.wav &)
(timeout 11 pw-record -P '{ stream.capture.sink = true }' --target $P --channels 1 --rate 48000 near-heard.wav &)
(timeout 11 pw-record --target $M --channels 1 --rate 48000 raw.wav &)
(timeout 11 pw-record --target mic.processed --channels 1 --rate 48000 proc.wav &)
(pw-play --target $P --volume ${1:-1.0} near48.wav &)
sleep 12; pkill -x pw-play; pkill -x pw-record
for sink in $S $P; do pactl set-sink-volume $sink ${before[$sink]}%; done
mic-mode wire
media-hold resume talkover
systemctl --user start screen-audio
python3 joint.py ref.wav near-heard.wav raw.wav proc.wav; python3 jointbands.py ref.wav near-heard.wav raw.wav proc.wav | tail -5

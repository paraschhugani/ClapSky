#!/bin/bash
set -eu
out=$1
mkdir -p "$out"
for voice in Daniel Samantha Karen Rishi Moira 'Eddy (English (US))' 'Flo (English (US))' 'Rocko (English (US))'; do
  for phrase in 'Hey Skydive' 'Hey Sky Dive' 'Hey Sky' 'Hey Skype' 'Hey Scott' 'Hey guys' 'the sky is blue' 'go skydiving' 'Skydive' 'hey Siri' 'Hi there' 'thanks guys'; do
    wav="$out/${voice%% *}-$phrase.wav"
    if [[ ! -s "$wav" ]]; then
      /usr/bin/say -v "$voice" -o "$wav" --file-format=WAVE --data-format=LEI16@16000 "$phrase"
    fi
  done
done

#!/bin/sh
# Generates the speech fixtures for the model tests with macOS's built-in voices.
set -e
cd "$(dirname "$0")/../Tests/Fixtures"
make() { # name voice text
  say -v "$2" -o "$1.aiff" "$3"
  afconvert -f WAVE -d LEF32@16000 -c 1 "$1.aiff" "$1.wav"
  rm "$1.aiff"
}
make en-two-sentences Daniel "The release is planned for Friday. Please review the pull request today. After that we can talk about the budget for next quarter, and whether we need another designer on the team."
make sv-two-sentences Alva "Mötet börjar klockan nio. Vi går igenom planen för nästa vecka. Sedan pratar vi om budgeten och om vi behöver fler personer i projektet."
make en-long Daniel "Good morning everyone. Today we will go through three topics. First, the release is planned for Friday, and we still need two reviews on the pull request. Second, the customer asked for a new export format, and we think it will take about two weeks. Third, the budget for next quarter is not final yet, so please send your estimates before Wednesday. Any questions so far? If not, let us start with the release. The main risk is the database migration, which has to run during the night. Anna will be on call, and Peter will check the dashboards in the morning. That is all for the release."
# Two voices taking turns, for speaker separation: Daniel, Samantha, Daniel, Samantha.
turns() {
  i=0
  for pair in "Daniel|The release is planned for Friday, and we still need two reviews on the pull request." \
              "Samantha|I can review it this afternoon. Is the database migration part of it?" \
              "Daniel|Yes, the migration runs during the night, so someone has to be on call." \
              "Samantha|Then I will take the call shift, and I will check the dashboards in the morning."; do
    say -v "${pair%%|*}" -o "turn$i.aiff" "${pair#*|}"
    afconvert -f WAVE -d LEI16@16000 -c 1 "turn$i.aiff" "turn$i.wav"
    rm "turn$i.aiff"
    i=$((i+1))
  done
  python3 -I - <<'PY'
import wave
out = wave.open("two-voices-16.wav", "wb")
out.setnchannels(1); out.setsampwidth(2); out.setframerate(16000)
for i in range(4):
    w = wave.open(f"turn{i}.wav", "rb")
    out.writeframes(w.readframes(w.getnframes()))
    out.writeframes(b"\0\0" * 12000)   # 0.75 s between turns
out.close()
PY
  afconvert -f WAVE -d LEF32@16000 -c 1 two-voices-16.wav en-two-voices.wav
  rm turn*.wav two-voices-16.wav
}
turns
echo "fixtures written to $(pwd)"

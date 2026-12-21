# Speaker quality after a real meeting

Measured on a 28-minute stand-up with five other people (others track):

- The offline diarizer merged two people into one voice. Whether it finds four or five voices
  depends on tiny sample differences (FluidAudio's own decoder: 4, afconvert/ffmpeg: 5); the
  threshold behaves erratically (0.55 → 3, 0.65 → 4, 0.9 → 1) and `minSpeakers`/`numSpeakers`
  leave the extra cluster empty. Neither knob is a fix.
- Embedding each turn on its own shows it plainly: the merged voice's long turns fall into two
  groups 0.70 apart (cosine), while splitting a genuine single voice gives 0.14.
- About 120 s of speech got no turn (short remarks), and those words went to whoever spoke before.
  Voice matching on a stretch is reliable from 1.5 s (95–100 % agree with the diarizer), not below
  (66 % at 1–1.5 s).
- The odd lines on my track are real speech on my mic (headset, no leak from the call): nothing to fix.

## Changes

1. **Split merged voices** (`OverhearCore/VoiceSplit.swift`). Each turn of 1 s or more gets an
   embedding. Per voice, the long turns (≥ 2 s) are split in two (duration-weighted 2-means,
   farthest-pair start). The split stands when both halves have ≥ 20 s and are ≥ 0.5 apart; it is
   tried again on each half. The larger half keeps the id, the other gets a new unique one. Turns
   under 1 s stay with the larger half. A split voice's embedding becomes its half's mean.
2. **Name short remarks by voice.** Words with no turn are grouped into stretches (gap < 0.5 s);
   a stretch of ≥ 1.5 s is embedded and becomes a turn of the nearest voice (distance < 0.7).
   Shorter ones keep today's fallback (nearest turn within 1 s, else the previous speaker).
3. **Attendees from the calendar.** With calendar access, the event's attendees (not me, not rooms)
   go into the front matter, and the Name speakers window offers them, with the library's names,
   as suggestions beside each name field.

Constants are calibrated on one meeting; check them again after the next few.

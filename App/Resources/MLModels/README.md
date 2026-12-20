# ML Models

The trained "Steve" wake-word model is bundled inside the `SteveVoice` package
at `../../../Packages/SteveVoice/Sources/SteveVoice/Resources/SteveWakeWord.mlmodel`.
Xcode compiles it to `SteveWakeWord.mlmodelc` inside
`SteveVoice_SteveVoice.bundle`.

Model details:

- CreateML `MLSoundClassifier` (`.audioFeaturePrint` + `.multilayerPerceptron`,
  50 iterations).
- Input: `audioSamples` float32 at 16 kHz, window `[15600]` samples (0.975 s).
- Output: `target` (String) and `targetProbability` (Dictionary `wake` / `other`).
- Trained on synthetic macOS voices reading "Steve", "Hey Steve", "Hi Steve",
  "Okay Steve", "Hey, Steve", and "Steve?". Training voices: Samantha (en-US),
  Daniel (en-GB), Karen (en-AU), and Rishi (en-IN) at 165 and 190 wpm.
- Hard negatives include "Hey Steven", "Steven", "Stephen", "Hey Stephen",
  "Stefan", "Hey Stefan", "Stevie", "Hey Stevie", "Stephanie", "Stevens",
  "Stevenson", "Even", "Sleeve", "Leave", "Please", "Believe", "Achieve",
  "Receive", "Hey Siri", "Siri", "Hey Sam", "Hey Alex", and short command
  phrases. General negatives cover common assistant commands and chatter.
- `WakeWordDetector` resamples microphone audio to 16 kHz, keeps a rolling
  window, and requires two consecutive windows at or above the selected
  threshold (0.7).

Evaluation:

- Separate holdout evaluation on three natural voices that are never used for
  training or threshold selection: Moira (en-IE), Aman (en-IN), and Tessa
  (en-ZA), at 175 and 200 wpm.
- Threshold is selected on five separate calibration voices with varied
  accents (Daria bg-BG, Geeta te-IN, Ioana ro-RO, Laura sk-SK, Melina el-GR)
  that are not used in training or holdout. The rule keeps hard-negative and
  overall negative false positives at or below 1% on the pooled calibration
  voices; full ties keep the higher threshold.
- Full results, per-voice and per-phrase breakdowns, and the threshold sweep are
  in `WAKE_WORD_EVALUATION.md`. At the selected threshold 0.7, holdout detection
  is 58.7% of trials (positive clips triggered at any offset: 86.1%), overall
  negative false positives are 0.6% (hard negatives 0.9%, general negatives
  0.0%), and "Hey Steven" false positives are 0.0%.
- Reproduce with `scripts/wake-word/train_wake_word.sh` (macOS `say` voices and
  Xcode CreateML required). CreateML training is stochastic, so rerunning the
  script can change the exact rates slightly.

Accuracy limits: the model was trained and checked with synthetic macOS voices
only. Real human voices, accents, distance from the microphone, and noisy rooms
have not been validated on hardware. If a better model is trained later, drop a
compiled `SteveWakeWord.mlmodelc` with the same input/output names into the main
app bundle; the detector checks the main bundle before the package resource.

If no model is present, `WakeWordDetector` falls back to on-device speech
recognition watching the transcript for the token "Steve". The energy heuristic
is only a development stand-in and is never used as a silent replacement when a
real model is available.

# UI registry

The visual patterns Speek uses. New UI must match these.

### Recording indicator (OSD)

File: `Speek/OSD/RecorderOSD.swift`
Last updated: 2026-12-17

| Property | SwiftUI value |
| --- | --- |
| Window | Non-activating borderless `NSPanel`, level `.statusBar`, all Spaces, never key. Larger than the content and 24 pt past the screen edge, so shadows are not cut; clear parts let clicks through |
| Position | Settings > Position (`speek.osd.position`): Bottom (default), Top, Left, Right; centered on that edge of the visible frame, 14 pt in, on the screen with the pointer |
| Style | Settings > Indicator (`speek.osd.style`): Pill (default) or Full. Full shows its panel only while listening; every other state uses the pill |
| Shape | `Capsule(style: .continuous)`, 36 pt high, min width 96; upright on Left and Right while listening and working (36 pt wide, min 72 pt high) |
| Material | `.glassEffect(.clear.tint(.black.opacity(0.08)).interactive())`, border white 0.18 at 0.6 pt, shadow black 0.18 radius 16 y 6 |
| Waveform | 64 x 18 pt Canvas. A 3 pt bar every 0.1 s, 2.5 pt gaps, newest on the right (bottom when upright) drifting at 55 pt/s, mirrored on the midline, faded over the first 14 pt; height springs in with ~25% overshoot (step response, tau 0.09 s, 4.2 Hz). Scale follows the loudest recent syllable; under 5 dB above the room stays a dot. Bars carry a 1.2 pt black 0.28 shadow for light backgrounds |
| Voice swell | Pill scales up to 1.08 with the level, spring response 0.22, damping 0.45 |
| Working | Mini spinner plus 12 pt medium label (spinner only when upright) |
| Nested button | Black 0.78 capsule, 29 pt high, 11.5 pt semibold label, concentric with the pill (4 pt inset) |
| Motion | Pops in from 0.4 scale at the edge, spring response 0.42, damping 0.58; state changes spring 0.38 / 0.66 with a blur-and-scale content swap; opacity only with Reduce Motion |

Pattern notes: One line of text at most. Messages auto-hide (3.5 s, or 8 s with Copy). Click the pill to finish a hands-free dictation or dismiss a message. Never shows a transcript preview. The indicator is bouncy and playful on purpose (the owner asked for it), not the minimal-motion rule used elsewhere.

Full style (`FullIndicator`, the panel from the first Speek):

| Property | SwiftUI value |
| --- | --- |
| Window | Same panel, 520 x 190 so the shadow is not cut; shown only while listening |
| Shape | `RoundedRectangle(cornerRadius: 18, style: .continuous)`, 420 x 112 |
| Material | `.glassEffect(.regular.tint(.black.opacity(0.62)))`, border white 0.08 at 0.8 pt, shadow black 0.35 radius 24 y 10 |
| Top (72 pt) | Scrolling waveform: 2.5 pt bars, 2 pt gap, mirrored on the midline, newest on the right, older bars fade to 0.35; dotted baseline where nothing is recorded yet. 14 pt medium status text with spinner or symbol in the other states |
| Divider | 1 pt white 0.10 |
| Bottom (40 pt) | `mic` symbol and 13 pt caption at white 0.7 ("Dictating into Zen"); trailing key hints: 13 pt label plus 20 pt key caps (white 0.14 fill, radius 5, 10.5 pt rounded semibold) |
| Motion | Appears at once (keyboard-triggered, many times a day); fades out in 0.15 s as the pill takes over; hint buttons press to 0.96 |

Level: both read the recorder's `AudioMeter` on every frame. The recorder follows the room's noise floor (drops at once, rises 1 dB/s). The full waveform uses `level` (speech shows 4 dB above the floor and fills 24 dB above that); the pill scales `aboveFloor` to your loudest recent syllable.

### Main window shell

File: `Speek/UI/MainWindow.swift`
Last updated: 2026-12-17

| Property | SwiftUI value |
| --- | --- |
| Window | Dark appearance, transparent titlebar, unified compact toolbar, 980 x 700 default, 760 x 520 minimum |
| Frame material | `NSVisualEffectView` `.sidebar`, behind window |
| Icon rail | 56 pt wide; 38 pt buttons, 18 pt SF Symbols, selected fill white 0.09, radius 11; Settings pinned to the bottom |
| Canvas | `windowBackgroundColor`, radius 14, 6 pt inset from the window's right and bottom |
| Sections | History (`tray`), Vocabulary (`character.book.closed`), Settings (`gearshape`) |

Pattern notes: Selecting a rail item redraws its symbol with `.drawOn`. Closing the window returns Speek to the menu bar only.

### Pages, sections, and rows

Files: `Speek/UI/SettingsRow.swift` (shared), `Speek/UI/ModelsView.swift`, `Speek/UI/VocabularyView.swift`, `Speek/UI/SettingsView.swift`
Last updated: 2026-12-17

| Property | SwiftUI value |
| --- | --- |
| Page | `PageScroll`: max width 720, centered, 24 pt sides, 36 pt top |
| Header | `PageHeader`: 25 pt semibold title, one 13 pt secondary summary line of live state, trailing controls |
| Header controls | `SpeekSearchField`, `HeaderIconButton` and `HeaderMenu`: 30 pt squares, white 0.075 fill, radius 8, press scale 0.96 |
| Section title | 12 pt semibold secondary, 12 pt leading inset (matches History's day headers) |
| Section surface | White 0.03 fill, white 0.045 stroke, radius 12 continuous, rows clipped to it |
| Section footer | 11 pt tertiary, for the one sentence a section needs |
| Row | `SettingsRow`: 13 pt title, 11 pt secondary detail line, trailing control; 14 x 11 pt padding, min height 44; no icons, no info buttons |
| Warnings | Detail line with an orange `exclamationmark.circle.fill` |
| Toggles | `.switch`, `.controlSize(.small)` |
| Model rows | 16 pt radio mark (accent fill, white dot), whole row selects, hover white 0.025 |
| Lists (Vocabulary) | `HoverRow`, same as History rows; pinned section headers ("Added by you", "Learned from your corrections") |

| Updates row | Settings > General, last row. Detail says the state (checks every 6 hours / x.y.z is out / latest / the failure). Control: Check Now, Update, Try Again (`SpeekActionButtonStyle`), or a small spinner while checking or downloading. The menu bar shows "Update to Speek x.y.z" above Quit only when one is out. |

Pattern notes: Every page states its live state in the summary line instead of a tagline. Explanations are one short detail line under the title, never a popover. Settings is one page (no tabs); Permissions move to the top only while one is missing. Secondary actions sit in hover controls or the header's ellipsis menu.

### History list

File: `Speek/UI/DictationHistoryView.swift`
Last updated: 2026-12-17

| Property | SwiftUI value |
| --- | --- |
| Header | 25 pt semibold title; one 13 pt secondary summary line (dictations, words, time saved); search plus a 30 pt `ellipsis` menu (Export, Clear History) |
| Grouping | Day sections (Today, Yesterday, weekday, date) with pinned 12 pt semibold secondary headers |
| Row | No card, no divider; 12 pt padding, 2 pt gap; hover fill white 0.035, radius 10, 120 ms ease-out |
| Time column | 12 pt tertiary, monospaced digits, 58 pt wide, first-baseline aligned with the text |
| Text | 13 pt, 2 lines, click to expand (0.22 s smooth, none with Reduce Motion) |
| Meta line | 14 pt app icon, 11 pt app name secondary, word count tertiary |
| Actions | Copy and Delete appear on hover only; press scale 0.96, 120 ms ease-out; copy swaps to a checkmark with `.symbolEffect(.replace)` |

Pattern notes: The text leads; everything else recedes. Secondary actions live in the ellipsis menu or appear on hover. Expanded rows show the names Speek read on screen for that dictation.

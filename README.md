# Crash for Cash 0.2.0

Go on shift, get hit by moving traffic, chain the hits, and let your lawyer bill the driver.
For fans of Insurance Fraud in Saints Row.
Story mode only. No game files changed, no voice lines.

![An eight-hit combo in the middle of the road](screenshots/combo.jpg)

![A paid claim, with Lou texting his approval](screenshots/payout.jpg)

| Texts from Lou | Your claims |
| --- | --- |
| ![The Messages tab of the SueMe app](screenshots/app-messages.jpg) | ![The Claims tab of the SueMe app](screenshots/app-claims.jpg) |

![Starting a shift](screenshots/on-shift.jpg)

## You need

- GTA VI on PC, version 1.0.2.1, story mode
- [VISE](https://github.com/letilav0/VISE/releases) 0.9.5 or newer, with its `scripts/lib` folder

**Status:** an early release for story mode. If something breaks, open an issue and paste the `[crash for cash]` lines from `vise.log`.

## Install

1. Back up your save folder. Payouts are real in-game money and stay in your save.
2. Install VISE if you do not have it, then download and unzip the latest release of this mod.
3. Copy both of these into VISE's `scripts` folder (the one next to `vise.ini`, not `mods`):
   - `scripts/crash_for_cash.luau`
   - `scripts/crash_for_cash_assets` (the whole folder)
4. Load a save. Start a shift with **F9**, by holding **both sticks in** (L3 + R3) for half a second, or from the **SueMe** app on your phone.

To uninstall, delete both. Lou's texts are kept in the mod's own file, so none are left in your save.

## How to play

- Get knocked down by a moving car with a driver. Parked cars and slow bumps do not count.
- Speed, distance, height, injuries and time on the floor all raise the bill, up to $5,000 before the combo.
- **Combo:** every car, person, wall, hard landing, long flight and splash adds 0.25 to the multiplier, up to x5. After you stand up you have 2.5 seconds to get hit again and keep it.
- **In the air:** steer with the left stick, or W A S D.
- **On the ground:** bounce with A / Cross / Space to reach the next car. Every car that hits you gives you another bounce.
- **Adrenaline:** hits fill the pink bar. When it is full, the next car throws you much further.
- You are patched up between hits, but one very hard hit can still kill you.
- You are healed after each claim. If you die, the claim is void.
- Every claim raises suspicion, and claiming near an earlier spot raises it more. At the top, payouts stop for two minutes.

**The SueMe app:** left and right switch between Messages and Claims, up and down scroll the chat, Cross / A / Enter starts or ends a shift, Circle / B / Backspace closes it. The prompts follow the controller you are using. Some runners do not say which controller it is; the app then starts with Xbox buttons and shows an **Icons** button (Y / Triangle) that switches between Xbox, PlayStation and Nintendo and remembers your choice.

Your shift is paused during story missions, so its healing and payouts stay out of them. Set `CLAIMS_ON_MISSIONS = true` to change that.

The small card after a hit shows the total. The full bill is in the app under Claims.

The key, controller buttons, rates and limits are at the top of the script. For the game's own physics, set `LAUNCH_POWER`, `AIR_STEER` and `MAX_BOUNCES` to 0. `MAX_COMBO = 1` turns the combo off. For other buttons, change `PAD_SHIFT`, for example `{ "LB", "Y" }`. `{}` turns it off.

## If something goes wrong

Look for lines with `[crash for cash]` in `vise.log`.

| Line | Meaning |
|---|---|
| `ready` is missing | The script did not load |
| `UI kit was not found` | VISE's `scripts/lib` folder is missing |
| `the SueMe app is on the phone` is missing | The app icon was not added; the line before it says why |
| `the app is on the phone's screen` | The app was put on the phone. If you still see the normal home screen, send this line and the `one second later` line after it |
| `app opened, controller:` | Which controller VISE found, and which prompts are shown |
| `showing the app beside the phone` | No phone or screen was found, so the app opened in a side panel this time |
| `the game's look is not ready` | Normal on some runners. The mod uses its own look-alike font |
| `the game refused its message card` | Lou's texts use the mod's own card instead |
| `fell over, but no moving car was close` | The fall was seen, but no car counted; the line says how far and how fast the nearest one was |
| `a mission started, claims are paused` | Normal. If it appears outside a mission, set `CLAIMS_ON_MISSIONS = true` and report it |
| `payout failed` | The bank refused the money |

If the phone's screen ever misbehaves, set `APP_ON_HANDSET = false` at the top of the script.

## Credits

Drawn with VISE's UI kit. The way an app is put on the phone's own screen was worked out by [phone-kit](https://github.com/dazacode/phone-kit), vise-trailer and Palmshift; [ViceNet](https://github.com/trevaun23/ViceNET) found that the game may not report a mod's screen back. Fonts: Albert Sans and Bebas Neue (SIL Open Font License, see `FONT-LICENSES.txt`), used when the game's own font cannot be read. The portrait, icon and sound were made for this mod.

## License

MIT, see `LICENSE`. The fonts in `sheet.png` have their own license, see `scripts/crash_for_cash_assets/FONT-LICENSES.txt`.

# HandsFree Chef

A touchless recipe reader and smart-kitchen controller for iPhone. Prop the phone up on the
kitchen counter and move through a recipe, and switch the kitchen light, extractor fan, oven,
kettle and blinds, with hand gestures in front of the front camera, so you never touch the
screen with messy hands.

- SwiftUI, iOS 27+, iPhone only (portrait), no third-party dependencies in the app
- Front camera via AVFoundation, hand tracking via Vision `VNDetectHumanHandPoseRequest`
- Smart-home devices over **MQTT 3.1.1 with TLS**, a protocol client written from scratch on
  Apple's Network framework; a simulated kitchen runs on your Mac
- Camera images never leave the phone; the only network traffic is device commands and states
  on your own Wi-Fi

## Contents

1. [Requirements](#requirements)
2. [Opening the source code](#opening-the-source-code)
3. [Running on an iPhone](#running-on-an-iphone)
4. [Presentation](#presentation) · [Screenshots](#screenshots) · [Using cooking mode](#using-cooking-mode) · [Adding your own recipes](#adding-your-own-recipes) · [Gestures](#gestures)
5. [How gesture recognition works](#how-gesture-recognition-works) — the algorithm and the code behind it, with [worked examples](#worked-examples-with-real-numbers)
6. [Smart Kitchen (IoT)](#smart-kitchen-iot) — MQTT, the simulator, setup, security and reliability
7. [Tuning `GestureConfig`](#tuning-gestureconfig) · [Evaluation mode](#evaluation-mode-for-the-course-report) · [Architecture](#architecture)

## Requirements

- A Mac with **Xcode 27.2** or newer (free from the Mac App Store).
- An **Apple ID** signed in to Xcode. A free account is enough to run on your own iPhone.
- An **iPhone running iOS 27** or newer, and a USB-C / Lightning cable for the first connection.
- For the Smart Kitchen: [Homebrew](https://brew.sh) to install the Mosquitto broker, and
  Python 3 for the simulated devices (`setup.sh` installs its one package, `paho-mqtt`, into
  `simulator/.venv`). The iPhone and Mac must share a Wi-Fi network.
- **Gestures need a real device.** The iOS Simulator has no front camera, so it shows
  "Camera unavailable" and only the touch buttons work there.

## Opening the source code

1. **Get the folder.** Clone the Git repository, or copy the whole project folder to your Mac.
   It must contain `recipe-gesture.xcodeproj` next to the `recipe-gesture/` and
   `recipe-gestureTests/` folders.
2. **Open the project.** Double-click `recipe-gesture.xcodeproj` in Finder, or in Xcode use
   **File → Open…** and pick it, or from Terminal in the project folder run:

   ```sh
   open recipe-gesture.xcodeproj
   ```

   Open the `.xcodeproj`, not a single `.swift` file, so Xcode loads the app, its tests and
   the shared **recipe-gesture** scheme.
3. **Find your way around.** The Project navigator (⌘1, left sidebar) shows the folders below.
   Use **⇧⌘O** (Open Quickly) and type a type name such as `GestureClassifier` to jump to it.

```
recipe-gesture.xcodeproj        the Xcode project (targets, build settings, scheme)
Config/Info.plist               extra Info.plist keys (Bonjour service type)
simulator/                      smart-kitchen simulator (broker setup, devices, dashboard)
recipe-gesture/                 app source code (every file here is compiled automatically)
  App/                          app entry point, settings
  Recipes/                      recipe models, storage, list / detail / editor screens
  Cooking/                      cooking mode screen, view model, timers, banner, chime
  Camera/                       AVFoundation capture, permission, preview
  Vision/                       Vision hand-pose detection → HandFrame, joint overlay
  Gestures/                     GestureConfig, GestureClassifier, HandTrackingPipeline
  Evaluation/                   evaluation logger, metrics, CSV export
  SmartHome/                    MQTT client, smart-kitchen devices, kitchen screens
  Resources/                    recipes.json, timer chime
recipe-gestureTests/            unit tests (XCTest)
scripts/                        generators for the chime and app icon
```

If you only want to study gesture recognition, start with the four files in
[How gesture recognition works](#how-gesture-recognition-works).

## Running on an iPhone

### First time (about 5 minutes)

1. **Sign in to Xcode.** Xcode → Settings… → **Accounts** → **+** → Apple ID.
2. **Connect the iPhone** with a cable and unlock it. Tap **Trust** on the iPhone when it asks
   "Trust This Computer?" and enter the passcode.
3. **Turn on Developer Mode** on the iPhone: Settings → Privacy & Security → **Developer Mode**
   → on, then restart the phone when asked and confirm. (The switch only appears after the
   iPhone has been connected to Xcode once.)
4. **Choose your signing team.** In Xcode, click the blue **recipe-gesture** project at the
   top of the Project navigator → target **recipe-gesture** → **Signing & Capabilities** →
   tick *Automatically manage signing* and pick your **Team** (your name, "Personal Team" for
   a free account). If Xcode says the bundle identifier is not available, change
   `aut.recipe-gesture` to something unique, e.g. `com.yourname.handsfreechef`.
5. **Pick the iPhone as the run destination.** In the toolbar at the top centre of the Xcode
   window, click the device name next to the scheme **recipe-gesture** and choose your iPhone
   under *iOS Device*. Not "Any iOS Device", not a simulator.
6. **Run** with **⌘R** (or the ▶ button). Xcode builds, installs and opens the app.
7. **Trust the developer** (first install only): if the iPhone says "Untrusted Developer", go
   to Settings → General → **VPN & Device Management** → your Apple ID → **Trust**, then open
   *HandsFree Chef* from the home screen.
8. Open a recipe → **Start cooking** → allow camera access.

### Installing an updated version

Connect and unlock the phone, select it as the run destination and press **⌘R** again. The new
build replaces the old one; your saved recipes and settings are kept. Only deleting the app
removes its data.

To work without a cable: Window → **Devices and Simulators** → select the iPhone → tick
**Connect via network**. Afterwards ⌘R works while the Mac and iPhone share a Wi-Fi network.

### Troubleshooting

| Problem | Fix |
|---|---|
| "Your team has no devices from which to generate a provisioning profile" | The iPhone isn't selected as the run destination yet. Select it in the toolbar (step 5) and press ⌘R; Xcode registers the device with your team automatically. |
| iPhone missing from the destination menu | Reconnect the cable, unlock the phone, tap **Trust**. Check Window → Devices and Simulators; if it is listed there but not in the menu, restart Xcode. |
| "Developer Mode disabled" | Step 3, then restart the iPhone. |
| "Untrusted Developer" when opening the app | Step 7. |
| App stops opening after about 7 days | Free accounts sign apps for 7 days. Press ⌘R in Xcode again; your data stays. A paid developer account signs for a year. |
| Gestures do nothing | Check the corner preview: its border turns green when a hand is seen. See [Gestures](#gestures) for how to perform them, and turn on Settings → *Draw hand joints*. |

If you deny camera access, cooking mode explains why the camera is needed, offers an
**Open Settings** button, and the on-screen Back / Next / timer buttons keep working.

### Running the tests

In Xcode press **⌘U**, or from the command line:

```sh
xcodebuild test -project recipe-gesture.xcodeproj -scheme recipe-gesture \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

The tests use synthetic joint data and a fake MQTT connection, so they run fine in the
simulator (151 tests; the 3 end-to-end MQTT tests are skipped unless the kitchen simulator is
running, see [Testing the IoT part](#testing-the-iot-part)).

## Presentation

[`docs/HandsFree-Chef-Gesture-Recognition.pptx`](docs/HandsFree-Chef-Gesture-Recognition.pptx):
23 slides with speaker notes on how the gesture recognition works, where it lives in the code,
and worked examples of every calculation.

## Screenshots

<p>
<img src="docs/screenshots/list.png" width="200" alt="Recipe list">
<img src="docs/screenshots/detail.png" width="200" alt="Recipe details">
<img src="docs/screenshots/banner.png" width="200" alt="Cooking mode with the Next step banner">
<img src="docs/screenshots/timer.png" width="200" alt="Cooking mode with the timer running">
<img src="docs/screenshots/evaluation.png" width="200" alt="Cooking mode with the evaluation panel">
</p>

<p>
<img src="docs/screenshots/kitchen.png" width="200" alt="Smart Kitchen tab with five devices, the kettle offline">
<img src="docs/screenshots/kitchen-handsfree.png" width="200" alt="Hands-free kitchen control with the kitchen light selected">
</p>

Top row, from left: recipe list · recipe details · a recognised swipe shows the "Next step →" banner ·
a held open palm starts the step timer · evaluation mode panel. Bottom row: the Smart Kitchen
tab connected over TLS (the kettle was unplugged on the simulator, so its Last Will marked it
offline) · hands-free kitchen control. Taken in the iOS Simulator,
which has no camera, so the corner preview says "Camera unavailable"; on an iPhone it shows
your hand (and its joints when *Draw hand joints* is on).

## Using cooking mode

- Stand the phone upright about 0.5–1 m away with the front camera facing you, in decent light.
- Keep your whole hand inside the small preview in the top-right corner. Its border turns
  **green** while a hand is detected. Turn on **Settings → Draw hand joints** to see the
  skeleton the recogniser is using.
- Every recognised gesture shows a short banner ("Next step →") and a haptic tap.
- The screen stays awake while cooking mode is open.
- Each step with a timer has its own countdown. Timers keep running when you move to
  another step (they appear as chips above the controls), and a chime plus haptic plays
  when any of them finishes, even with the silent switch on.

## Adding your own recipes

- Tap **+** on the recipe list (or **Add a recipe** under *My recipes*).
- Fill in a title, optional description, servings, ingredients and steps. Turn on **Timer** for
  any step that needs a countdown and set minutes/seconds.
- Swipe left on an ingredient or step to remove it; touch and hold a step to move it up or down.
- **Save** lists anything that's missing (title, at least one ingredient, at least one step,
  timers with a length). Your recipes can have 1–20 steps.
- Open one of your recipes and use the **⋯** menu to **Edit** or **Duplicate** it; delete it
  from the editor or by swiping it left in the list.
- Sample recipes can't be changed, but **Duplicate** makes an editable copy.

Your recipes are stored as JSON in the app's Application Support folder
(`user-recipes.json`) on this iPhone only, with nothing synced or uploaded. If that file is
ever unreadable, the app keeps it as `user-recipes-unreadable-<time>.json` instead of
overwriting it and shows a warning on the list.

## Gestures

| Gesture | How | Action |
|---|---|---|
| 👈 Swipe right → left | Move an open hand quickly across the camera, right to left as you see it in the preview | Next step |
| 👉 Swipe left → right | Same, left to right | Previous step |
| ✋ Open palm | Hold an open hand still, fingers spread, for about half a second | Start / resume the current step's timer |
| ✊ Fist | Hold a closed fist still for about half a second | Pause the current step's timer |

After any gesture there is a 1 s cooldown, so the movement back after a swipe is not read
as a second swipe.

## How gesture recognition works

Gesture recognition is a **three-stage pipeline**. Only the middle stage uses machine
learning, and that model is Apple's. The app's own logic is a small rule-based classifier you
can read in one sitting.

```
 Front camera          Vision (Apple ML model)           GestureClassifier (app rules)        UI
 640×480, 30 fps  ──▶  21 hand joints + confidence  ──▶  swipe / open palm / fist     ──▶  next step,
 CameraService         HandPoseDetector → HandFrame      + confidence                      timer, banner
       │                                                                                    ▲
       └──── HandTrackingPipeline: background queues, drops frames while Vision is busy ────┘
                                          AsyncStream<HandTrackingEvent>
```

### Where it lives in the code

| Stage | File | Key code |
|---|---|---|
| 1. Capture frames | `recipe-gesture/Camera/CameraService.swift` | `configure()` (line 93): front camera, 640×480 preset (line 103), drop late frames (line 117), rotate to portrait (line 127). `captureOutput(…)` (line 87) receives each frame. |
| 2. Run the pipeline | `recipe-gesture/Gestures/HandTrackingPipeline.swift` | `start()` (line 74) returns the `AsyncStream`; `enqueue(_:)` (line 129) drops frames while Vision is busy; `process(_:)` (line 148) runs Vision then the classifier on the background queue; `applyThermalState(_:)` (line 182) switches to 15 fps when hot. |
| 3. Find hand joints (ML) | `recipe-gesture/Vision/HandPoseDetector.swift` | `detect(in:)` (line 39) runs `VNDetectHumanHandPoseRequest` (`maximumHandCount = 1`, line 34) and copies the 21 points into a `HandFrame`. |
| Joint data model | `recipe-gesture/Vision/HandFrame.swift` | `HandJoint`, `JointPoint`, `HandFrame`; `fingerTipsAndPIPs` (line 14) and `centerJoints` (line 22) define which joints the rules use. |
| 4. Classify gestures (rules) | `recipe-gesture/Gestures/GestureClassifier.swift` | `process(_:)` (line 90) runs the steps below; `pose(of:)` (line 123), `centre(of:mirrored:)` (line 145), `detectSwipe(…)` (line 166), `detectStaticHold(…)` (line 188), `fire(…)` (line 216). |
| Thresholds | `recipe-gesture/Gestures/GestureConfig.swift` | Every number used by the rules. |
| 5. Act on the gesture | `recipe-gesture/Cooking/CookingView.swift`, `CookingViewModel.swift` | `runHandTracking()` (CookingView line 169) reads the stream with `for await`; `handle(_:)` → `action(for:)` (CookingViewModel line 164) maps swipe ← → next, swipe → → previous, palm → start timer, fist → pause. |
| Tests | `recipe-gestureTests/GestureClassifierTests.swift`, `SyntheticHand.swift`, `WorkedExampleTests.swift` | 25 tests feeding synthetic hands into the classifier, plus tests that check every number in the [worked examples](#worked-examples-with-real-numbers). |

### Stage A — Vision finds the hand (machine learning)

`VNDetectHumanHandPoseRequest` is a pre-trained neural network inside Apple's Vision framework.
For each camera frame it returns **21 landmarks**, each with an (x, y) position normalized to
0…1 (origin bottom-left of the image) and a **confidence** from 0 to 1:

```
              thumb       index     middle      ring      little
 tip            ●           ●          ●          ●          ●
 DIP / IP       ●           ●          ●          ●          ●
 PIP / MP       ●           ●          ●          ●          ●
 MCP / CMC      ●           ●          ●          ●          ●      ← knuckles (MCP)
                                    ● wrist
```

The app does not train a model. `HandPoseDetector` runs the request, times it (the latency
shown in evaluation mode) and converts Vision's result into the plain `HandFrame` struct, so
the classifier never imports Vision and can be tested with made-up hands.

### Stage B — the classifier's rules (`GestureClassifier.process`)

A **rule-based geometric classifier with temporal filtering**. For every frame:

1. **Filter by confidence.** Joints with confidence < 0.5 are ignored. If the **wrist** or the
   **middle-finger MCP** knuckle is missing, the frame is skipped.
2. **Cooldown.** For 1.0 s after any gesture, frames are ignored. This is a refractory period
   that stops one movement from firing twice, e.g. the hand moving back after a swipe.
3. **Hand centre.** The centroid of the wrist and the four finger MCP knuckles:

   `centre = (wrist + indexMCP + middleMCP + ringMCP + littleMCP) / 5`

   These joints hardly move when fingers bend, so the centre tracks the whole hand. Its x is
   **mirrored** (`x' = 1 − x`) because the camera image is not mirrored but the preview the user
   watches is; after flipping, "right → left" means right → left *as the user sees it*.
4. **Swipe: sliding-window displacement test.** The centres from the last 0.5 s (≈ 15 frames)
   are kept. The newest centre is compared with the one in the window farthest away horizontally:

   `dx = x_now − x_far`, `dy = y_now − y_far`

   It is a swipe if **|dx| > 0.25** (a quarter of the frame width) **and |dy| < 0.5 · |dx|**
   (mostly horizontal). `dx < 0` → *swipe left* (right → left, next step); `dx > 0` → *swipe
   right* (previous step). A slow drift never covers 0.25 within 0.5 s, so it is rejected.
5. **Static pose: per-finger distance rule.** For the index, middle, ring and little fingers,
   compare the fingertip's and the PIP joint's distance from the wrist:

   | Finger state | Test |
   |---|---|
   | extended | `distance(tip, wrist) > distance(PIP, wrist)` |
   | curled | `distance(tip, wrist) < distance(PIP, wrist)` |

   All four extended → **open palm**; all four curled → **fist**; otherwise no pose. The thumb
   is left out: it folds sideways across the palm, so this distance test doesn't fit it well.
6. **Debounce: consecutive-frame counter.** A pose must be seen in **12 frames in a row**
   (≈ 0.4 s at 30 fps) while the hand centre stays within **0.08** of where the hold began.
   Any other frame restarts the count. The movement limit keeps an open-hand swipe from also
   counting as "open palm held".
7. **Fire.** The gesture is emitted with a **confidence** (the mean Vision confidence of the
   joints used), the cooldown starts, and the swipe history and hold counter are cleared.

Swipes are checked before static poses on each frame. The work per frame is a few dozen
arithmetic operations, so the classifier adds microseconds. Vision is the expensive step;
evaluation mode shows its real per-frame latency on your iPhone.

In pseudo-code:

```
for each frame:
    joints = joints with confidence ≥ 0.5
    if wrist or middleMCP missing: reset hold; continue
    if now < cooldownEnd: continue
    c = mirror(centroid(wrist, 4 × MCP))
    history = history + c, keep last 0.5 s
    far = sample in history with the largest |c.x − far.x|
    if |c.x − far.x| > 0.25 and |c.y − far.y| < 0.5·|c.x − far.x|:
        fire(c.x < far.x ? SWIPE_LEFT : SWIPE_RIGHT)
    else:
        pose = OPEN if all 4 tips farther than PIPs, FIST if all closer, else NONE
        if pose == NONE: reset hold
        elif pose == hold.pose and |c − hold.anchor| ≤ 0.08: hold.count += 1
        else: hold = (pose, anchor: c, count: 1)
        if hold.count ≥ 12: fire(pose)

fire(g): emit g; cooldownEnd = now + 1.0 s; clear history and hold
```

### Worked examples with real numbers

Every number below is checked by `recipe-gestureTests/WorkedExampleTests.swift`, so these
examples always match what the code does.

**Coordinates.** Vision gives each joint an `x` and `y` between 0 and 1, as fractions of the
camera image: `x = 0` is the left edge and `1` the right edge, `y = 0` the bottom and `1` the top.
Distances are in the same units, so `0.25` means a quarter of the image.

#### 1. Hand centre (step 3)

| Joint | x | y |
|---|---|---|
| wrist | 0.62 | 0.30 |
| index MCP | 0.55 | 0.45 |
| middle MCP | 0.60 | 0.47 |
| ring MCP | 0.65 | 0.46 |
| little MCP | 0.70 | 0.43 |
| **sum** | **3.12** | **2.11** |

```
mean x = 3.12 ÷ 5 = 0.624
mean y = 2.11 ÷ 5 = 0.422
mirror: x′ = 1 − 0.624 = 0.376      → the user sees the hand 37.6 % from the left edge
```

#### 2. A swipe, frame by frame (step 4)

At 30 fps a frame arrives every 1 ÷ 30 = 0.033 s. `x′` is the mirrored hand centre. "far x′" is
the centre in the last 0.5 s that is farthest away sideways from the current one.

| Frame | Time (s) | x′ | y | far x′ | dx = x′ − far | \|dy\| | limit 0.5·\|dx\| | Swipe? |
|---|---|---|---|---|---|---|---|---|
| 1 | 0.000 | 0.75 | 0.42 | 0.75 | 0.00 | 0.00 | 0.00 | no |
| 2 | 0.033 | 0.75 | 0.42 | 0.75 | 0.00 | 0.00 | 0.00 | no |
| 3 | 0.067 | 0.71 | 0.43 | 0.75 | −0.04 | 0.01 | 0.02 | no, \|dx\| ≤ 0.25 |
| 4 | 0.100 | 0.65 | 0.43 | 0.75 | −0.10 | 0.01 | 0.05 | no, \|dx\| ≤ 0.25 |
| 5 | 0.133 | 0.58 | 0.44 | 0.75 | −0.17 | 0.02 | 0.085 | no, \|dx\| ≤ 0.25 |
| 6 | 0.167 | 0.52 | 0.44 | 0.75 | −0.23 | 0.02 | 0.115 | no, 0.23 ≤ 0.25 |
| **7** | **0.200** | **0.47** | **0.45** | **0.75** | **−0.28** | **0.03** | **0.14** | **yes → swipe ←** |

```
frame 7:  |dx| = |0.47 − 0.75| = 0.28 > 0.25            ✓ far enough
          |dy| = |0.45 − 0.42| = 0.03 < 0.5 × 0.28 = 0.14 ✓ level enough
          dx < 0 → hand moved toward the left of the screen → right → left → NEXT STEP
```

A slow drift of 0.2 per second moves only 0.2 × 0.5 = 0.10 inside any 0.5 s window, which is
never more than 0.25, so it is never a swipe.

#### 3. Open palm or fist (step 5)

Wrist at (0.50, 0.30). Distance = √(Δx² + Δy²). For example, the index fingertip of the open
hand is at (0.42, 0.64): Δ = (−0.08, 0.34), so √(0.0064 + 0.1156) = √0.1220 = **0.349**.

| Finger | PIP → wrist | open hand: tip → wrist | extended? | fist: tip → wrist | curled? |
|---|---|---|---|---|---|
| index | 0.228 | 0.349 | yes (0.349 > 0.228) | 0.126 | yes (0.126 < 0.228) |
| middle | 0.250 | 0.400 | yes | 0.130 | yes |
| ring | 0.238 | 0.369 | yes | 0.130 | yes |
| little | 0.211 | 0.313 | yes | 0.135 | yes |
| **result** | | | **4 of 4 → open palm** | | **4 of 4 → fist** |

Pointing with one finger gives 1 extended and 3 curled: not 4 of 4, so no pose.

#### 4. Hold, score and cooldown (steps 1, 6, 7)

| Question | Calculation | Result |
|---|---|---|
| Is the hand still? | hold began at (0.40, 0.45), now (0.42, 0.46): √(0.02² + 0.01²) = √0.0005 | 0.022 ≤ 0.08 → keep counting |
| When does it fire? | hold starts at 10.000 s; frame 12 is 11 frames later: 10 + 11 × 0.0333 | 10.367 s |
| Frame confidence | 9 joints (wrist, 4 tips, 4 PIPs): (0.95 + 0.91 + 0.93 + 0.90 + 0.86 + 0.89 + 0.92 + 0.84 + 0.81) ÷ 9 = 8.01 ÷ 9 | 0.89 |
| Gesture confidence | mean of the 12 frame confidences | sent with the gesture |
| Cooldown ends | 10.367 + 1.0 | 11.367 s |
| A weak joint | ring tip confidence 0.42 < 0.5 → dropped → pose unknown | count restarts |
| Phone hot (15 fps) | 12 × 15 ÷ 30 | 6 frames, about the same 0.4 s |

### Why rules instead of training a model?

- **No training data needed.** Vision already solves the hard part (finding joints); four
  gestures are easy to describe geometrically.
- **Explainable and tunable.** Every decision maps to one threshold in `GestureConfig`, which you
  can change and measure with evaluation mode.
- **Testable.** The classifier is a pure function of joint positions and timestamps, so unit
  tests check exact behaviour, including edge cases like a slow drift or low confidence.
- **Fast.** No second model to run, so latency stays at roughly one Vision call per frame.

### Real-time behaviour

- Vision runs on a **background serial queue**, never on the main thread.
- If a new frame arrives while Vision is still busy, it is **dropped, not queued**, so the app
  always works on the newest frame (latency stays about one frame).
- When the iPhone gets hot (`ProcessInfo.thermalState` serious/critical) the camera drops to
  **15 fps** and the hold count is scaled to 6 frames, so a hold still takes ≈ 0.4 s.
- Results reach the UI through an **`AsyncStream`**, read with `for await` on the main actor.

## Smart Kitchen (IoT)

The **Kitchen** tab controls smart-kitchen devices with the same hand gestures. Because this is
a course project without real hardware, the devices are simulated on your Mac, but they talk to
the app exactly as real devices would: over the network, through an MQTT broker, encrypted.

### What MQTT is

MQTT (Message Queuing Telemetry Transport) is the standard messaging protocol for IoT devices.
Devices do not talk to each other directly: everyone connects to one server, the **broker**,
and **publishes** messages to named **topics** or **subscribes** to topics to receive them.

```
 iPhone app ──publish──▶  hfc/kitchen/light/set    {"on":true,"rid":"3fa1c2d0"}  ──▶ kitchen light
            ◀─────────── hfc/kitchen/light/state  {"on":true,"level":80,"rid":"3fa1c2d0"} ◀── publishes
                                      ▲
                          Mosquitto broker on your Mac (TLS, port 8883)
```

Features this project uses:

| MQTT feature | Used for |
|---|---|
| **QoS 1** (at least once) | Every command is resent until the broker acknowledges it (PUBACK). |
| **Retained messages** | The broker keeps each device's last `config`, `state` and `availability`, so the app knows everything the moment it connects. |
| **Last Will** | Each device registers "offline" on its `availability` topic; if it vanishes (Wi-Fi drop, unplugged), the broker publishes it automatically. |
| **Wildcards** | The app subscribes to `hfc/kitchen/+/config` etc., so new devices appear without code changes. |
| **Keep-alive** | Ping every 15 s; a silent connection is detected and replaced. |

### Topics and messages

| Topic | Published by | Retained | Payload |
|---|---|---|---|
| `hfc/kitchen/<id>/config` | device | yes | `{"id","name","kind":"light/fan/plug/kettle/blinds","level":bool,"confirm":bool,"order"}` |
| `hfc/kitchen/<id>/state` | device | yes | `{"on":bool,"level":0-100,"rid":"<request id>"}` |
| `hfc/kitchen/<id>/availability` | device / broker (Last Will) | yes | `online` / `offline` |
| `hfc/kitchen/<id>/set` | app, QoS 1 | no | `{"on":bool}`, `{"on":bool,"level":0-100}` or `{"alert":"flash"}`, always with `"rid"` |

**Command confirmation.** Each command carries a random request ID (`rid`). The device applies
it and publishes its new state with the same `rid`; only then does the app show the change. The
app measures two times per command: **broker ack** (PUBACK) and **round trip** (confirmed state).
No confirmation within 2.5 s → "Kitchen light didn't respond".

### The simulated kitchen

| Device | Kind | Level | Notes |
|---|---|---|---|
| Kitchen light | light | brightness | blinks when a recipe timer ends |
| Extractor fan | fan | speed | |
| Oven | smart plug | – | needs confirmation to switch **on** (safety) |
| Kettle | kettle | – | switches itself off after boiling (30 s), so the app sees device-initiated changes |
| Window blinds | blinds | open % | |

Each device is its own MQTT client with its own Last Will, like separate hardware. The
dashboard at **http://localhost:8080** shows them live with the last 60 MQTT messages, and lets
you act "physically": **Switch** flips a device's own switch (the app updates within a moment),
**Unplug** is a power cut: the device switches off and drops its connection without warning,
so the broker announces it offline (its Last Will). An unplugged device can't be switched until
you press **Plug in**.

### Setting it up

On the Mac (once):

```sh
brew install mosquitto              # the MQTT broker
cd ~/development/recipie-app/recipe-gesture
./simulator/setup.sh                # certificates, accounts, broker config; prints the app password
```

`setup.sh` creates everything under `simulator/runtime/` (not committed) and copies the
certificate authority into the app as `Resources/mqtt-ca.pem`, so **build and install the app
from Xcode after running it** (⌘R).

Every time you want to use it:

```sh
./simulator/run.sh                  # broker + Bonjour advertisement + devices + dashboard; Ctrl-C stops
```

On the iPhone (once): the iPhone and Mac must be on the **same Wi-Fi**.
1. Open the **Kitchen** tab → **Set up**, or Settings → Smart Kitchen → Kitchen hub.
2. Username `hfc-app`; paste the password `setup.sh` printed → **Save password and connect**.
3. Allow **Local Network** access when iOS asks. If macOS asks whether `mosquitto` may accept
   incoming connections, choose **Allow**.

"Find the hub automatically" uses Bonjour (`_mqtt._tcp`). If that doesn't work on your network,
turn it off and type the Mac's address, which `run.sh` prints ("This Mac 192.168.x.x").

### Controlling devices

**Touch:** each card has **Turn on/off** and, for light, fan and blinds, a level slider.

**Hands-free:** tap **Hands-free control**.

| Gesture | Action |
|---|---|
| 👈 swipe right → left | next device |
| 👉 swipe left → right | previous device |
| ✋ open palm held | switch on (the oven asks for a second ✋ within 5 s) |
| ✊ fist held | switch off (never needs confirmation) |
| 🤏 pinch thumb + index, then raise or lower the hand | set the level 0–100 %; open the fingers to finish |

**Pinch-and-move algorithm** (`Gestures/LevelControlTracker.swift`):
1. Hand size = distance(wrist, middle knuckle); pinch ratio = distance(thumb tip, index tip) ÷ hand size,
   so it works at any distance from the camera.
2. Ratio < 0.35 for 4 frames in a row → adjusting starts from the device's current level.
3. Level = start level + (hand height now − height at start) ÷ 0.35 × 100, clamped to 0–100.
   Example: start 40 %, hand raised by 0.07 of the image height → 40 + 0.07 ÷ 0.35 × 100 = **60 %**.
4. Ratio > 0.55 (fingers open) or hand lost → finished; the final level is sent.
   Updates are sent at most 5 times a second, and other gestures are ignored while pinching
   and for 0.6 s after.

### Context-aware features in cooking mode

| Context | Sensor | What happens |
|---|---|---|
| Kitchen is dark | camera exposure metadata (EXIF brightness, APEX Bv below 0 for 3 s) | "It's dark in here. Turn the kitchen light on?" |
| Step mentions the oven ("oven", "preheat", "bake") | recipe text | "This step needs the oven. Switch it on?" |
| A recipe timer finishes | timer | the kitchen light blinks (besides the chime) |
| Phone is picked up or moving | accelerometer + gyroscope (Core Motion) | gestures pause until the phone is still for 0.8 s |

While a suggestion is shown, **✋ accepts** and **✊ dismisses** (instead of starting or pausing
the timer), or tap Yes / Not now. Dismissed suggestions stay quiet: the light for 5 minutes, the
oven for that step. Both features can be switched off in Settings → Smart Kitchen. The camera's
brightness reading comes from exposure metadata because auto-exposure hides darkness in the
pixels themselves.

### Security and privacy

| Measure | Where |
|---|---|
| **TLS** (1.2+, the simulator negotiates 1.3); no unencrypted listener | `MQTTClient.makeTLSOptions`, `simulator/setup.sh` |
| **Certificate pinning:** the app trusts only certificates from the CA `setup.sh` created, issued for `hfc-broker`; any other certificate, even a publicly trusted one, is rejected | `MQTTClient.evaluate(_:anchoredTo:serverName:)` |
| **Authentication:** no anonymous access; separate accounts for the app and the devices | `simulator/runtime/passwd` (generated) |
| **Least privilege (ACL):** the app may only *write* `…/set` and *read* the rest; devices the opposite, so the app cannot fake a device's state | `simulator/runtime/acl` (generated) |
| **Password in the Keychain** (`AfterFirstUnlockThisDeviceOnly`), never in UserDefaults or the code | `KeychainStore`, `BrokerSettings` |
| **Input validation:** topics must match `hfc/kitchen/<id>/<channel>` with a strict id format; payloads over 4 KB, unknown device kinds and malformed JSON are ignored; at most 20 devices | `KitchenTopics.parse`, `SmartHomeService` |
| **Safety:** the oven needs a confirming second gesture or tap to switch on | `KitchenControlViewModel`, `SmartKitchenView` |
| **Privacy:** video stays on the phone; only small JSON commands go to the hub on the local network. iOS asks for Local Network permission | `Config/Info.plist`, `INFOPLIST_KEY_NSLocalNetworkUsageDescription` |

### Reliability

- **Delivery:** QoS 1 commands are resent (up to 3 times, about every 0.8 s) until the broker
  acknowledges them.
- **No late commands:** every command lives for at most 2.5 s, the same time after which the
  app reports "didn't respond". An older command is never retried, queued or resent after a
  reconnect, so an oven can't switch on half a minute after you were told it failed.
- **Reconnect:** exponential back-off 1, 2, 4, 8, 16, 30 s with ±20 % jitter. Wrong
  credentials stop the retries and say why ("Not authorised").
- **Dead connections:** detected by keep-alive within ~45 s; a CONNACK must arrive within 10 s.
- **Confirmed state only:** the UI shows what the device reports, not what was requested;
  unconfirmed commands time out after 2.5 s with a message.
- **Offline devices:** Last Will marks them offline, and their controls are disabled. If the
  phone itself loses the hub (e.g. Wi-Fi drops), every device is shown offline at once and
  waiting commands are reported as failed, until the hub is back.
- **Background:** the connection closes cleanly when the app goes to the background and
  reconnects when it returns (not on every brief interruption such as Control Center or a
  permission prompt, which would cut a connection attempt short).

### Measuring it

In evaluation mode the export also writes `HandsFreeChef-eval-<date>-commands.csv`
(`sent_at, device, command, source, outcome, broker_ack_ms, round_trip_ms`), and the summary
gains `device_commands`, `device_commands_by_gesture`, `device_commands_superseded` (level
updates replaced by newer ones while pinching; not counted as failures),
`device_command_success_rate`,
`broker_ack_mean_ms` and `device_round_trip_mean/median/p95_ms`. The Kitchen tab also shows the
last commands with their round-trip time.

### Where it lives in the code

| File | Responsibility |
|---|---|
| `SmartHome/MQTTPacket.swift` | MQTT 3.1.1 encoder/decoder and stream framing (pure, byte-level tests) |
| `SmartHome/MQTTClient.swift` | Connection on Network framework: TLS + pinning, keep-alive, QoS 1 retries, reconnect |
| `SmartHome/SmartDevice.swift` | Topic scheme, device config/state/command models |
| `SmartHome/SmartHomeService.swift` | Device discovery, state, commands and their confirmation, Bonjour discovery |
| `SmartHome/KitchenControlViewModel.swift` | Gesture → device actions, oven confirmation, pinch level |
| `SmartHome/KitchenContextRules.swift` | Dark-room and oven-step rules |
| `Gestures/LevelControlTracker.swift` | Pinch-and-move continuous gesture |
| `Camera/MotionMonitor.swift` | Phone-moving detection (Core Motion) |
| `SmartHome/KeychainStore.swift`, `BrokerSettings.swift` | Credentials and hub settings |
| `simulator/` | `setup.sh`, `run.sh`, `simulator.py` (devices + dashboard), `dashboard.html` |

### Testing the IoT part

Unit tests (always run): MQTT byte layouts and framing, the topic parser, the device service with
a fake connection (discovery, confirmation, timeouts, offline devices), kitchen gestures, pinch,
context rules, motion detection, command CSV.

End-to-end tests against the live simulator (TLS round trip, wrong password, certificate
pinning) are skipped unless you pass the app password:

```sh
./simulator/run.sh        # in another terminal
TEST_RUNNER_HFC_MQTT_PASSWORD=$(python3 -c 'import json; print(json.load(open("simulator/runtime/credentials.json"))["app_password"])') \
  xcodebuild test -project recipe-gesture.xcodeproj -scheme recipe-gesture \
  -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:recipe-gestureTests/MQTTIntegrationTests
```

### Troubleshooting

| Problem | Fix |
|---|---|
| "Looking for the hub on this Wi-Fi…" never ends | Is `run.sh` running? Same Wi-Fi? Settings → Privacy & Security → Local Network → HandsFree Chef on. Or enter the Mac's address manually. |
| "Connection refused" | The broker isn't running, or macOS Firewall blocks `mosquitto`: allow it in System Settings → Network → Firewall. |
| "Secure connection failed" | The app has an old or no pinned certificate: run `setup.sh` again and rebuild the app. |
| "Not authorised" | Wrong password: copy it again from `setup.sh`'s output or `simulator/runtime/credentials.json`. |
| A device shows "Offline" | It was unplugged on the dashboard: press **Plug in**. |

## Tuning `GestureConfig`

All thresholds live in one struct: `recipe-gesture/Gestures/GestureConfig.swift`. To tune
them, edit the default values there, or pass a custom config where the pipeline is created
in `CookingView` (`HandTrackingPipeline(config: myConfig)`). Distances are in normalized
image units, where 1.0 is the full width or height of the camera frame.

| Property | Default | What it does | Tune when |
|---|---|---|---|
| `minimumJointConfidence` | `0.5` | Joints below this Vision confidence are ignored. Frames without a confident wrist and middle-finger MCP are skipped. | Raise to reduce noise in good light; lower if hands are often lost in dim light. |
| `staticHoldFrames` | `12` | Consecutive matching frames for open palm / fist (≈ 0.4 s at 30 fps). | Raise if palm/fist fire by accident; lower to make them snappier. |
| `nominalFrameRate` | `30` | Frame rate `staticHoldFrames` refers to. When the phone gets hot the camera drops to 15 fps and the hold count is scaled so a hold still takes the same time. | Only if you change the capture frame rate. |
| `staticMaxMovement` | `0.08` | How far the hand centre may drift during a hold. Stops a slow swipe with an open hand from also starting the timer. | Raise if holds get interrupted by small hand tremor. |
| `swipeMinHorizontalDisplacement` | `0.25` | Horizontal travel of the hand centre that counts as a swipe. | Raise if swipes fire during normal hand movement; lower if swipes are missed when you stand far away. |
| `swipeWindow` | `0.5` s | The travel must happen within this sliding window. | Raise for slower swipes; slow drifts are rejected because they don't cover the distance in time. |
| `swipeMaxVerticalRatio` | `0.5` | Vertical travel must be under this fraction of horizontal travel. | Lower to reject diagonal motion more strictly. |
| `cooldown` | `1.0` s | Nothing is recognised for this long after a gesture. | Lower for faster repeated swipes; raise if return strokes still double-fire. |
| `mirrorHorizontally` | `true` | Camera frames are not mirrored but the preview is. Flipping x makes "right → left" mean right → left as the user sees it. | Set to `false` only if you mirror the capture connection yourself. |

After changing thresholds, run the unit tests (`GestureClassifierTests`) and use
**Evaluation mode** on a device to measure the effect.

## Evaluation mode (for the course report)

Turn it on in **Settings** (gear icon on the recipe list) → **Research → Evaluation mode**.
Cooking mode then shows a yellow panel with:

- live processed **fps**, **average Vision latency** (last 30 frames), and the capture
  frame-rate cap when throttled for heat,
- the **last recognised gesture** with its confidence and a running score
  (correct / ground truth, false positives),
- **"I did:" buttons** (👈 👉 ✋ ✊). Tap the one you just performed **right after** each gesture.
  This is the ground truth.

While evaluation mode is on, every processed frame (Vision latency, whether a hand was
found, dropped frames, capture fps) and every recognised gesture (timestamp, type,
confidence) is logged. Export with the share icon in the panel, or in **Settings →
Evaluation session → Export session CSV** (AirDrop, Files, Mail, …). **Reset session**
clears the log.

### How gestures are matched

A recognised gesture counts for a ground-truth tap if it happened between **3 s before** and
**1 s after** the tap. Taps are matched in order, preferring a recognition of the same type,
then the closest one in time. Each recognition can match only one tap.

| Outcome | Meaning |
|---|---|
| `correct` | Tap matched by a recognition of the same type |
| `misclassified` | Tap matched by a recognition of a different type |
| `missed` | Tap with no recognition in the window (false negative) |
| `false_positive` | Recognition with no tap in the window |

Accuracy = correct / ground-truth taps, precision = correct / recognised gestures.

### Worked example: accuracy and precision

A session with 20 ground-truth taps: 16 recognised correctly, 1 recognised as the wrong
gesture, 3 not recognised at all, and 2 gestures recognised when no tap was near.

```
matching:  tap at 13.1 s → window 13.1 − 3 = 10.1 s … 13.1 + 1 = 14.1 s
           swipe recognised at 12.4 s is inside and the same type → correct

accuracy  = correct ÷ taps        = 16 ÷ 20            = 80.0 %
precision = correct ÷ recognised  = 16 ÷ (16 + 1 + 2)  = 84.2 %
missed    = 3   false positives = 2   misclassified = 1
```

The live overlay's **fps** is the number of frames processed in the last second, and its
**latency** is the mean Vision time of the last 30 frames.

### Exported files

`HandsFreeChef-eval-<date>-events.csv`: one row per event, in time order.

| Column | Description |
|---|---|
| `record` | `frame`, `gesture` or `ground_truth` |
| `session_time_s` | Seconds since the first logged event (one monotonic clock for all rows) |
| `wall_time` | ISO-8601 wall-clock time |
| `frame_pts_s` | Camera presentation timestamp of the frame (frames and gestures) |
| `gesture` | Gesture type (`swipeLeft` = right→left/next, `swipeRight`, `openPalm`, `fist`) |
| `confidence` | Mean Vision joint confidence of the recognised gesture |
| `latency_ms` | Vision processing time for the frame |
| `hand_detected` | `1` if a hand was found in the frame |
| `dropped_frames` | Total frames dropped so far because Vision was busy |
| `capture_fps` | Camera frame-rate cap (30, or 15 when the device is hot) |
| `outcome` | Match result for gesture and ground-truth rows |

`HandsFreeChef-eval-<date>-summary.csv` holds `metric,value` rows: session duration,
frames processed and dropped, mean processed fps, latency mean / median / p95 / max,
correct / misclassified / missed / false positives, accuracy, precision, and per-gesture
performed / correct / recognised / recall.

## Architecture

MVVM, with one folder per concern:

| Folder | Contents |
|---|---|
| `App/` | App entry point, `RootView` (Recipes and Kitchen tabs), `AppSettings` (persisted toggles), `SettingsView` |
| `Recipes/` | `Recipe` models, `RecipeValidator`, `RecipeLoader`, `RecipeStore` (samples + saved user recipes), `RecipeDraft` + editor, list and detail screens |
| `Cooking/` | `CookingView` + `CookingViewModel`, `StepTimer` state machine, banner, chime player |
| `Camera/` | `CameraService` (AVCaptureSession), permission helper, preview layer, access card |
| `Vision/` | `HandPoseDetector` (Vision → plain `HandFrame`), joint overlay |
| `Gestures/` | `GestureConfig`, `GestureClassifier` (pure, no Vision/AVFoundation), `LevelControlTracker` (pinch), `HandTrackingPipeline`, `HandTrackingMonitor` |
| `SmartHome/` | MQTT protocol and client, device model, `SmartHomeService`, kitchen screens, context rules, Keychain |
| `Evaluation/` | `EvaluationLogger`, `EvaluationMetrics`, `CSVExporter`, overlay and export UI |
| `Config/Info.plist` | Info.plist keys build settings can't express (the Bonjour service list) |
| `simulator/` (outside the app) | Kitchen simulator: broker setup, simulated devices, dashboard |

**Data flow and threading.** The camera delivers 640×480 frames, rotated upright, on its own
serial queue. If Vision is still busy with the previous frame, the new frame is **dropped,
not queued**. Otherwise it goes to a background serial Vision queue, which runs hand-pose
detection and then the `GestureClassifier`. Results go to the UI through an `AsyncStream`
of `HandTrackingEvent`s (`frame`, `gesture`, `frameRateChanged`, …), which `CookingView`
consumes on the main actor (or `KitchenControlView` in hands-free kitchen control). The MQTT
client keeps its own serial queue and reports to `SmartHomeService` through another
`AsyncStream`. Nothing heavy runs on the main thread. When
`ProcessInfo.thermalState` is `.serious` or `.critical` the camera drops to 15 fps.

## Scripts

- `scripts/generate_chime.py` regenerates `Resources/timer-chime.wav` (Python stdlib only).
- `swift scripts/generate_app_icon.swift` regenerates the app icon.

### Retaking the screenshots

Debug builds read a few launch environment variables, so the simulator can open a screen
without tapping (`SIMCTL_CHILD_` passes them through `simctl launch`):

```sh
SIMCTL_CHILD_HFC_OPEN_RECIPE=aglio-e-olio SIMCTL_CHILD_HFC_START_COOKING=1 \
SIMCTL_CHILD_HFC_DEMO_ACTIONS=next,start \
  xcrun simctl launch "iPhone 17" aut.recipe-gesture
xcrun simctl io "iPhone 17" screenshot timer.png
```

`HFC_OPEN_RECIPE=<id>` opens a recipe, `HFC_START_COOKING=1` enters cooking mode,
`HFC_DEMO_ACTIONS=next,back,start,pause` runs those actions as if the gestures had been
recognised, `HFC_NEW_RECIPE=1` opens the recipe editor, `HFC_TAB=kitchen` opens the Kitchen tab,
`HFC_HANDS_FREE=1` opens hands-free kitchen control, and `HFC_BROKER_HOST=127.0.0.1` with
`HFC_BROKER_PASSWORD=…` connects to the simulator without typing. Release builds ignore them.

## Known limitations

- Portrait only; one hand at a time (`maximumHandCount = 1`).
- Timers only alert while the app is in the foreground. Cooking mode keeps the screen awake
  for this reason.
- Recognition gets worse in very dim light or when the hand fills less than about a tenth
  of the frame.
- Smart-kitchen devices are simulated; no real hardware was available. The app speaks plain
  MQTT 3.1.1, so a real device or bridge that uses the same topics would work, but none was tested.
- The hub connection is closed while the app is in the background, so devices can't be
  controlled from the lock screen.
- The simulator's certificates are valid for 365 days; run `./simulator/setup.sh --force` and
  rebuild the app after that.

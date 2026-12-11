# 高鐵 Train Alarm

An iPhone alarm that wakes you before your THSR (高鐵) stop. It **only makes sound through your headphones**, so it never disturbs other passengers. If no headphones are connected, it **only vibrates**.

## How it decides when to wake you

| Source | What it does |
|---|---|
| **Timetable** (built in, or live from TDX) | Rings at *arrival time − your lead time* (e.g. 5 min before), or as the train leaves the stop before yours ("1 stop before" mode). |
| **GPS** | Compares where you are with where the timetable says the train should be, to work out how late it's running. If it's 2 min or more late, the alarm moves later to match (keeping 1 min to spare). It never moves the alarm earlier. As a safety net, it also rings once you're within 2.5 km of your stop. |
| **Geofence backup** | If iOS closes the app, entering the area around your station relaunches it and rings. |
| **System backup alarm** (optional, iOS 26) | A real iOS alarm set 4 minutes after the app's alarm time, cancelled as soon as the app rings. ⚠️ Like the Clock app, it uses the **speaker** if no headphones are connected, so it's off by default. |

The app carries **THSR's official timetable inside it**, so it works with **no key and no internet**. If you add a free TDX key (Taiwan's official transport data service), it uses live TDX data instead, which also includes extra holiday trains and service alerts. Neither source has live per-train delay data. That's why GPS provides the "live" part: the trip screen shows **On time** or **N min late**, the next stop, and the arrival and alarm times adjusted for the delay.

### Where the sound goes
- **Headphones connected** (AirPods, any Bluetooth headphones, or wired): beeps in the headphones, getting louder, plus vibration.
- **No headphones**: vibration only, in strong bursts of three, plus a silent on-screen notification. Nothing ever comes out of the speaker.
- **Headphones disconnect while it's ringing**: the sound is muted immediately and it keeps vibrating.
- It stops by itself after **10 minutes**, and you can **snooze 2 minutes**.

### Other features
- **Already on the train?** Tap **I'm already on the train**. The app uses your GPS position and the built-in timetable to work out which train you're on, then you pick your stop.
- **Night screen** (🌙 on the trip screen): a dark, dim screen with just the countdown and your stop.
- **Hold to cancel**: you have to press and hold to cancel the alarm, so a bump in your pocket won't turn it off.
- **Lock Screen buttons**: when it rings, tap **I'm awake** or **Snooze 2 min** right on the Lock Screen or in the Dynamic Island.
- **Welcome tour** on first launch: explains the permissions and ends with a test alarm (replay it from ⚙︎ → Test).
- **Live Activity**: countdown on the Lock Screen and in the Dynamic Island.
- **Favourite routes** (★) and **nearest station** (📍) on the planner.
- **Stop list** for your train, with dots on the progress bar.
- **Alarm sound** choice (beeps / chime / rising) and maximum loudness, with a headphone preview.
- **Warnings before you sleep**: no headphones, low battery, low volume, or no location permission.
- **繁體中文**: the app follows your iPhone's language.

---

## Step-by-step: run it on your iPhone (first time)

You need: a Mac with **Xcode 26 or newer** (your iPhone runs iOS 26), your iPhone, and a cable.

### 1. Get the code onto your Mac
In the Terminal app:
```bash
git clone https://github.com/turyan1025/practice.git
cd practice
git checkout claude/ios-train-alarm-bluetooth-vq1ijs
open TrainAlarm/TrainAlarm.xcodeproj
```

### 2. Sign the app with your Apple ID
1. In Xcode: **Xcode menu → Settings → Accounts → "+" → Apple ID**, then sign in.
2. In the left sidebar, click the blue **TrainAlarm** project icon, then the **Signing & Capabilities** tab.
3. There are **three targets** in the list on the left. For **each** of them (**TrainAlarm**, **TrainAlarmWidgetExtension**, **TrainAlarmTests**): tick **Automatically manage signing** and set **Team** to your name (Personal Team).
4. If Xcode complains about the **Bundle Identifier**, change `com.turyan1025` to something unique in all three, e.g. `com.yourname.TrainAlarm`, `com.yourname.TrainAlarm.Widget`, `com.yourname.TrainAlarmTests`. The widget's ID must start with the app's ID.

### 3. Prepare your iPhone
1. Plug the iPhone into the Mac and tap **Trust** on the phone.
2. On the iPhone: **Settings → Privacy & Security → Developer Mode → On** (the phone restarts).

### 4. Run it
1. At the top of Xcode, choose your iPhone as the run destination (next to "TrainAlarm").
2. Press **▶ Run** (or ⌘R).
3. The first time, the iPhone may say "Untrusted Developer". Go to **Settings → General → VPN & Device Management → your Apple ID → Trust**, then press Run again.

> With a free Apple ID, the app stops opening after **7 days**. Just plug in and press Run again. A paid Apple Developer account ($99/yr) removes this limit.

### 5. (Optional) Add a free TDX key
The app works without one, using its built-in timetable. A key adds extra holiday trains and THSR service alerts.
1. Register at **https://tdx.transportdata.tw** (email verification; approval can take a little while).
2. Log in, then go to **會員中心 → API金鑰** and copy the **Client Id** and **Client Secret**.
3. In the app, tap the ⚙︎ gear → paste both → **Save key**.

### 6. Allow permissions
- **Location → "Always"** (iOS may first offer "While Using"; it asks about "Always" later, or change it in Settings → Train Alarm → Location).
- **Notifications → Allow** (for the silent wake-up banner).
- **Alarms → Allow**, only if you turn on the system backup alarm in ⚙︎.

### 7. Try the test alarm
⚙︎ → **Test alarm in 15 seconds** → lock your phone.
- With headphones in: you should hear beeps and feel vibration.
- Try again with headphones off: vibration only, no sound.

---

## Using it on the train
1. Choose **From** and **To** (or tap 📍 for the nearest station, or a ★ favourite). Pick **N min before** or **1 stop before**.
2. Tap **Find today's trains**, then tap your train. (Already sitting on the train? Tap **I'm already on the train** instead.)
3. Lock the phone and sleep. **Don't swipe the app away** in the app switcher; that stops it.
4. When it rings, tap **I'm awake** (or **Snooze 2 min**).

## Tips and limits
- **Battery:** the app stays awake by playing silence and using GPS, about like a navigation app. Start it after you board.
- **Volume:** set your volume to at least ~30%. The alarm can't change the system volume.
- **Underground stations** (Nangang, Taipei, Banqiao) have no GPS near the end, so the timetable alarm covers them.
- **Very short trips** (e.g. Taipei → Banqiao) may ring right away if the trip is shorter than your lead time.
- **Personal use only:** playing silent audio to stay awake usually isn't allowed on the App Store.

## Updating to a new version
Xcode changes the project file when you set your Team, which blocks `git pull`. In Terminal:
```bash
cd practice
git checkout -- TrainAlarm/TrainAlarm.xcodeproj
git pull
```
Then set the **Team** on all three targets again (step 2).

## Updating the built-in timetable
THSR changes its timetable a few times a year, and the app warns you when its copy is over 6 months old. To refresh it (no key needed), run this from the `practice` folder on your Mac, then press ▶ Run in Xcode again:
```bash
python3 TrainAlarm/tools/update_thsr_timetable.py
```
It reads next week's trains from www.thsrc.com.tw and takes several minutes. Avoid running it the week before a public holiday, since holiday weeks have extra trains. You can pick a normal week with `--week-start 2027-03-01` (a Monday).

## Sharing with friends and family
Friends don't need a TDX key. The easiest way to share is **TestFlight**, which needs the Apple Developer Program (US$99 a year):
1. Join at developer.apple.com, then set **Team** on all three targets to the paid team.
2. In Xcode: **Product → Archive → Distribute App → TestFlight & App Store**.
3. In App Store Connect → your app → **TestFlight**, add a public link or invite people by email.
4. They install the free **TestFlight** app and tap your link.

Apple reviews apps before outside testers can install them. The silent-audio keep-alive may not pass that review. If it's rejected, ask Claude to switch the app to staying awake with background location instead.

## Running the tests
Press **⌘U** in Xcode. The tests in `TrainAlarmTests/` check the wake-up decisions (timetable, GPS, late train, "1 stop before"), the built-in timetable and the on-train finder and run in a few seconds on the simulator.

## Code map (`TrainAlarm/TrainAlarm/`)
| File | What it does |
|---|---|
| `TrainAlarmApp.swift` | App entry point |
| `HomeView.swift` | Pick stations and a train |
| `WelcomeTourView.swift` | First-launch tour |
| `FindMyTrainView.swift`, `OnboardFinder.swift` | "I'm already on the train": guesses your train from GPS (unit-tested) |
| `ActiveTripView.swift` | Trip progress and the "Wake up!" screen |
| `SettingsView.swift` | Optional TDX key, sound, permissions, test alarm |
| `TripController.swift` | The brain: runs the trip, snooze, auto-stop, warnings |
| `WakeDecider.swift` | The pure "ring now or wait?" rule (unit-tested) |
| `DelayEstimator.swift` | Works out how late the train is from GPS and the timetable (unit-tested) |
| `SystemBackupAlarm.swift` | Optional iOS 26 AlarmKit backup alarm |
| `LiveActivityController.swift` | Lock Screen / Dynamic Island countdown |
| `Theme.swift` | Colours, cards, progress bar |
| `AlarmAudio.swift` | Headphone detection, alarm tone, vibration, background keep-alive |
| `LocationTracker.swift` | GPS updates + geofence around your stop |
| `TDXClient.swift` | Downloads stations, timetables, alerts from TDX (when you have a key) |
| `OfflineTimetable.swift`, `THSRTimetable.json` | The built-in THSR timetable |
| `Models.swift`, `Keychain.swift` | Data types and secure key storage |
| `../Shared/` | Code used by both the app and the widget (language, Live Activity data, Lock Screen alarm buttons) |
| `../TrainAlarmWidget/` | The Live Activity's look |
| `../TrainAlarmTests/` | Unit tests |
| `../tools/update_thsr_timetable.py` | Refreshes the built-in timetable |

## If something goes wrong
- **Build error in Xcode:** copy the red error message (click it in the Issue navigator, ⌘5) and send it to Claude.
- **"TDX didn't accept your key":** re-copy the Client Id and Secret. Your TDX account may also still be awaiting approval.
- **No sound but headphones are connected:** check the volume, and that the headphones are connected to the *iPhone* (not your Mac or iPad).

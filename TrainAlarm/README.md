# 高鐵 Train Alarm

An iPhone alarm that wakes you before your THSR (高鐵) stop. It **only makes sound through your headphones**, so it never disturbs other passengers. If no headphones are connected, it **only vibrates**.

## How it decides when to wake you

| Source | What it does |
|---|---|
| **Timetable** (from TDX) | Rings at *arrival time − your lead time* (e.g. 5 min before). |
| **GPS** | Measures how far the train is from your station. Rings early if you're close. If the train is running late, it holds the timetable alarm until you're actually close. |
| **Geofence backup** | If iOS closes the app, entering the area around your station relaunches it and rings. |

TDX (Taiwan's official transport data service) has timetables and service alerts for THSR, but **no live per-train delay data**. That's why GPS provides the "live" part.

### Where the sound goes
- **Headphones connected** (AirPods, any Bluetooth headphones, or wired): beeps in the headphones, getting louder, plus vibration.
- **No headphones**: vibration only, plus a silent on-screen notification. Nothing ever comes out of the speaker.
- **Headphones disconnect while it's ringing**: the sound stops right away and it keeps vibrating.

---

## Step-by-step: run it on your iPhone (first time)

You need: a Mac with **Xcode 16 or newer**, your iPhone, and a cable.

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
2. In the left sidebar, click the blue **TrainAlarm** project icon, then select the **TrainAlarm** target, then the **Signing & Capabilities** tab.
3. Tick **Automatically manage signing** and set **Team** to your name (Personal Team).
4. If Xcode complains about the **Bundle Identifier**, change it to something unique, e.g. `com.yourname.TrainAlarm`.

### 3. Prepare your iPhone
1. Plug the iPhone into the Mac and tap **Trust** on the phone.
2. On the iPhone: **Settings → Privacy & Security → Developer Mode → On** (the phone restarts).

### 4. Run it
1. At the top of Xcode, choose your iPhone as the run destination (next to "TrainAlarm").
2. Press **▶ Run** (or ⌘R).
3. The first time, the iPhone may say "Untrusted Developer". Go to **Settings → General → VPN & Device Management → your Apple ID → Trust**, then press Run again.

> With a free Apple ID, the app stops opening after **7 days**. Just plug in and press Run again. A paid Apple Developer account ($99/yr) removes this limit.

### 5. Get your free TDX key
1. Register at **https://tdx.transportdata.tw** (email verification; approval can take a little while).
2. Log in, then go to **會員中心 → API金鑰** and copy the **Client Id** and **Client Secret**.
3. In the app, tap the ⚙︎ gear → paste both → **Save key**. The station list should load.

### 6. Allow permissions
- **Location → "Always"** (iOS may first offer "While Using"; it asks about "Always" later, or change it in Settings → Train Alarm → Location).
- **Notifications → Allow** (for the silent wake-up banner).

### 7. Try the test alarm
⚙︎ → **Test alarm in 15 seconds** → lock your phone.
- With headphones in: you should hear beeps and feel vibration.
- Try again with headphones off: vibration only, no sound.

---

## Using it on the train
1. Choose **From** and **To**, set "Wake me N min before arrival".
2. Tap **Find today's trains**, then tap your train.
3. Lock the phone and sleep. **Don't swipe the app away** in the app switcher; that stops it.
4. When it rings, tap **I'm awake**.

## Tips and limits
- **Battery:** the app stays awake by playing silence and using GPS, about like a navigation app. Start it after you board.
- **Volume:** set your volume to at least ~30%. The alarm can't change the system volume.
- **Underground stations** (Nangang, Taipei, Banqiao) have no GPS near the end, so the timetable alarm covers them.
- **Very short trips** (e.g. Taipei → Banqiao) may ring right away if the trip is shorter than your lead time.
- **Personal use only:** playing silent audio to stay awake usually isn't allowed on the App Store.

## Code map (`TrainAlarm/TrainAlarm/`)
| File | What it does |
|---|---|
| `TrainAlarmApp.swift` | App entry point |
| `HomeView.swift` | Pick stations and a train |
| `ActiveTripView.swift` | Trip progress and the "Wake up!" screen |
| `SettingsView.swift` | TDX key, permissions, test alarm |
| `TripController.swift` | The brain: timetable + GPS logic and when to ring |
| `AlarmAudio.swift` | Headphone detection, alarm tone, vibration, background keep-alive |
| `LocationTracker.swift` | GPS updates + geofence around your stop |
| `TDXClient.swift` | Downloads stations, timetables, alerts from TDX |
| `Models.swift`, `Keychain.swift` | Data types and secure key storage |

## If something goes wrong
- **Build error in Xcode:** copy the red error message (click it in the Issue navigator, ⌘5) and send it to Claude.
- **"TDX didn't accept your key":** re-copy the Client Id and Secret. Your TDX account may also still be awaiting approval.
- **No sound but headphones are connected:** check the volume, and that the headphones are connected to the *iPhone* (not your Mac or iPad).

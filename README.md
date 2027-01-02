# PWC Tracker

A jet ski tracker for Apple Watch and iPhone. Use both together, or leave the phone on shore: the watch app does everything from ski setup to ride graphs on its own.

The Xcode project, targets and folders keep the original working name, GoSki.

## What it does

**While you ride**
- Current, max and average speed, distance, time, heart rate and zone
- Jump detection with airtime, estimated height and landing G
- Turns, donuts, lateral G, and 0–50 / 0–80 km/h launch times (or the mph and knot equivalents)
- Arrow and distance back to launch
- **Overboard** button that marks the spot and points back to it; a hard impact followed by a sudden stop marks it automatically
- Send your current position as a Maps link (a snapshot, not live tracking)
- Fuel estimate based on your ski's burn rate, with a warning once a third is used
- Turn back alert when the fuel left only just covers the way back, from the distance to launch, your pace so far and your ski's burn rate, with about 30% to spare. An estimate, not a promise
- Spots: an arrow and distance to each ramp, fuel stop, sandbar and hazard you've saved; save one where you are with a tap
- Lock Screen and Dynamic Island on the iPhone: speed, time and distance without unlocking. iOS only lets this start with the app open, so for a watch ride open it on the iPhone once
- Alerts for speed, distance from launch, sunset and high heart rate
- Water Lock when the ride starts and again when a paused ride goes on, so spray can't press buttons
- Auto-pause: the clock stops after 30 seconds of drifting and starts again when you ride off (never in lap racing)
- If the app or watch stops part-way, the same ride carries on: by itself after a crash on the watch, otherwise it asks
- Emergency check (off until you turn it on): after a possible fall it asks if you're OK. Without an answer it alerts your ride group and shows buttons to call or message your emergency contact
- Watch face: a button that starts a ride, and your ride time or last ride

**Afterwards**
- Route map coloured from the ride's slowest speed (blue) to its fastest (red)
- Speed and heart rate graphs on one shared time axis; touch a moment to see it on both and on the map
- Each ride sorted into sections: summary, laps or tow runs, graphs, and jumps
- Rides named after the part of day and the place ("Morning ride, Glenelg"). A name you type stays. Apple looks up the place from where the ride started
- Every ride on one map: tap a route to see which rides went there (iPhone)
- Photos taken during a ride, pinned along its route (iPhone). Read from the photo library by time each time a ride is opened; never copied, backed up or shared, and replay videos and ride cards leave them out
- Logbook and personal records, for all your jet skis or just one
- What's New, with pictures, after each update, and under Garage at any time (iPhone). Add each build's changes to `WhatsNew.swift`
- Season totals: hours, distance and top speed by month
- Compare two rides: where you were faster on the water they share (iPhone)
- Back up rides, jet skis and settings to your own iCloud, and import them on a new iPhone
- Share a ride card (route shape only, without the map or the place) or a GPX file

- Replay video of the route with speed and jumps (iPhone), with or without the map

**Ride types and upkeep**
- Launch checklist, off until turned on (Garage → Launch checklist, or Settings on the watch): life jacket, bung, kill cord and fuel, or your own list (edited on the iPhone). Ticks clear after each ride, and a ride can start without it
- Rego and insurance dates for each ski, shown for the last 30 days, with iPhone notifications 30 days before, 7 days before and on the day
- The watch keeps its last 20 rides once the iPhone has the older ones. It asks the iPhone again before removing any, keeps whatever isn't there, and its records still count them all
- Slow zones: circles on the map with their own limit, added with a touch and hold; the watch buzzes every few seconds while you're over it
- Lap racing: set a start line as you cross it, then see each lap live against your best
- Tow: counts wakeboard and tube runs automatically, with time and speed
- A 3, 2, 1 countdown starts each ride on the watch; tap to skip it
- Water Lock comes on by itself when a ride starts on the watch. To finish: hold the Digital Crown to unlock, then hold **Hold to finish**; the ride saves itself 15 seconds later. To stop for a while: unlock, tap **Pause**, then **Resume**, and Water Lock comes back on
- Tap a ride's map to open it full screen: pan, zoom, switch to satellite, and tap the route or drag the slider for speed, heart rate, distance and time at any spot
- Several jet skis: pick one at the start of a ride; each has its own fuel, engine hours and service log, and a ride can be moved to another ski later, with its hours and fuel
- Service log: counts engine hours and reminds you by hours or months

**Ride groups and live location** (iCloud)
- See your group on a map, and let people ashore follow you
- Off until you turn it on, visible only to people you invite, and ended with the ride
- Riders update about every 12 seconds while moving. A phone or cellular watch needs a signal
- Groups are made and joined on an iPhone; after that the watch uses them on its own

**Apple Health and Fitness**
- Rides are saved as Water Sports workouts with route, speed, calories and, from the watch, heart rate
- iPhone start screen shows today's Activity rings
- Max heart rate can be estimated from your age; iPhone-recorded rides estimate calories from your weight
- "Hey Siri, start a ride in PWC Tracker", also in Shortcuts

**Before you launch:** wind, gusts, temperature, UV, waves and the wind for the next hours, on the Ride page (iPhone) or under Wind & waves (watch). Nothing is fetched until you turn it on; after that the iPhone keeps it up to date while the page is open. You can turn it off again from the card.

## Free and Pro

Pro adds ride graphs, full screen ride maps, every ride on one map, personal bests, seasons, ride groups, slow zones, spots, courses, the launch checklist and more than one jet ski. Everything else is free. The rules are in `GoSkiKit/Sources/GoSkiKit/Pro.swift`.

- **Without Pro nothing is deleted or stops working:** zones, spots, courses, skis and a checklist that are already there stay in use and can be changed or removed. Only adding more is locked. The emergency check still alerts a group the rider was already in, and mates who need help are always shown.
- **Pro is free in every 0.x version,** with a switch under Garage → PWC Tracker Pro to see the free version. Version 1.0.0 ends that by itself, so **never submit a 0.x version to the App Store**.
- **The watch** goes by what the iPhone says, and by its own StoreKit record.
- **To sell it:** create any of `com.bradmairs.pwctracker.pro.lifetime`, `.yearly` or `.monthly` in App Store Connect. The app shows whichever are on sale, at Apple's price. Buying, refunds, expiry and approval were tested with Xcode's local test store only, as none exist yet. A subscription also needs links to a privacy policy and terms on the Pro screen.
- **Weather:** Open-Meteo's free service is for non-commercial use (see the end), so it needs a paid plan or a replacement before Pro is sold.
- `-demo -nopro` shows the free version with sample rides.

## Run it

Needs Xcode 16 or later, iOS 17+, watchOS 10+.

1. Open `GoSki.xcodeproj`.
2. For both the **GoSki** and **GoSkiWatch** targets, pick your team under *Signing & Capabilities*. If the bundle ID is taken, change it on both; the watch ID must be the phone ID plus `.watchkitapp`, and the watch target's `WKCompanionAppBundleIdentifier` build setting must match the phone ID.
3. Run the **GoSki** scheme on your iPhone to install both apps, or **GoSkiWatch** for the watch alone.

### iCloud, for ride groups

Needs a paid Apple Developer account. Everything else works without this.

1. In Xcode, for **both** targets, open *Signing & Capabilities* with your team selected. Under **iCloud**, tick **CloudKit** and tick the container `iCloud.com.bradmairs.pwctracker`. If it's missing or red, press **+** and add that exact name, then the refresh button.
2. If Xcode can't do that itself, go to [Identifiers](https://developer.apple.com/account/resources/identifiers/list): create an **iCloud Container** with that name, then open each App ID (`com.bradmairs.pwctracker` and `com.bradmairs.pwctracker.watchkitapp`), tick **iCloud**, choose **Include CloudKit support**, press **Edit**/**Configure**, select the container and save.
3. Run the app on a device signed in to iCloud, create a group and share a ride. This creates the `Rider` record type in the development database.
4. **Before TestFlight or the App Store:** in [CloudKit Console](https://icloud.developer.apple.com/) open **CloudKit Database**, choose the container, and press **Deploy Schema Changes**. Without this, sharing works in Xcode builds but fails for everyone else. Deployed record types and fields can't be removed later.

### Ride group alerts

Mates can be notified when a rider falls and doesn't answer. Besides the steps above, this needs:

1. **Push Notifications** on the phone's App ID (Xcode adds it with automatic signing).
2. A second record type, which is best made by hand so that no alert has to be sent. In CloudKit Console, development environment, create `Alert` with the fields `name` (Encrypted String) and `needsHelp` (Encrypted Int64).
3. Run the app from Xcode and tap **Notify me if a mate needs help** in a group, which creates the subscription type.
4. Then **Deploy Schema Changes**.

### iCloud backup

Garage → **iCloud backup** copies rides, jet skis, slow zones, spots, the checklist, courses and settings to the rider's own iCloud Drive space for the app (hidden from Files), and **Import from iCloud** adds what's missing on a new or reinstalled iPhone. By hand with **Back up now**, or after every change with **Back up automatically** (off until they turn it on). It uses iCloud Documents, so there's no CloudKit schema to deploy; the phone's App ID needs iCloud with the container above, which ride groups use already. To try it in the simulator without an account, launch with `-backupFolder <path>`.

### Watch face

The complications share data with the watch app through the App Group `group.com.bradmairs.pwctracker`, needed on `com.bradmairs.pwctracker.watchkitapp` and `com.bradmairs.pwctracker.watchkitapp.widgets`. Xcode sets this up with automatic signing.

If you use different bundle IDs, change the container in the files in `Config` and in `Shared/GroupService.swift` too.

To see the app with sample rides, add `-demo` to the scheme's launch arguments. `-demo -screen live` opens one screen directly; the Screenshots workflow uses this.

## Layout

| Folder | Contents |
| --- | --- |
| `GoSkiKit` | Ride engine, detectors, storage, GPX. Plain Swift with tests: `swift test --package-path GoSkiKit` |
| `Shared` | Sensors, Health, watch–phone sync and design, used by both apps |
| `GoSki` | iPhone screens |
| `GoSkiWatch` | Watch screens |
| `GoSkiWidgets`, `ActivityShared` | The Lock Screen ride; the second is also in the iPhone app |
| `GoSkiWatchWidgets`, `WidgetShared` | Watch face complications; the second is also in the watch app |

New files added to these folders are picked up by Xcode automatically.

## Know before you rely on it

- Jump, fall, turn and tow thresholds (`Detectors.swift`, `Tow.swift`) come from physics and simulated rides. They need tuning with real ones.
- Fuel is an estimate from speed. It doesn't read the ski's gauge.
- The emergency check can miss a fall, needs a signal to alert anyone, and never calls emergency services. Apple lets no app send a text by itself, so the message to your contact needs someone to press Send. It is not safety equipment.
- Conditions come from [Open-Meteo](https://open-meteo.com/), whose free API is for non-commercial use. A location rounded to about 1 km is sent, on the iPhone each time the weather updates. Apple looks up the place name. Get a paid plan or switch to WeatherKit before charging for the app.

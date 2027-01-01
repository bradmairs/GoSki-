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
- Alerts for speed, distance from launch, sunset and high heart rate
- Water Lock when the ride starts, so spray can't press buttons

**Afterwards**
- Route map coloured from the ride's slowest speed (blue) to its fastest (red)
- Speed and heart rate graphs on one shared time axis; touch a moment to see it on both and on the map
- Heart rate zones, fastest runs, biggest jumps
- Logbook and personal records
- Share a ride card (route shape only, no map) or a GPX file

- Replay video of the route with speed and jumps (iPhone), with or without the map

**Ride types and upkeep**
- Slow zones: circles on the map with their own limit; the watch buzzes every few seconds while you're over it
- Lap racing: set a start line as you cross it, then see each lap live against your best
- Tow: counts wakeboard and tube runs automatically, with time and speed
- Service log: counts engine hours and reminds you by hours or months

**Apple Health and Fitness**
- Rides are saved as Water Sports workouts with route, speed, calories and, from the watch, heart rate
- iPhone start screen shows today's Activity rings
- Max heart rate can be estimated from your age; iPhone-recorded rides estimate calories from your weight
- "Hey Siri, start a ride in PWC Tracker", also in Shortcuts

**Before you launch:** wind, gusts, waves and water temperature, fetched only when you tap.

## Run it

Needs Xcode 16 or later, iOS 17+, watchOS 10+.

1. Open `GoSki.xcodeproj`.
2. For both the **GoSki** and **GoSkiWatch** targets, pick your team under *Signing & Capabilities*. If the bundle ID is taken, change it on both; the watch ID must be the phone ID plus `.watchkitapp`, and the watch target's `WKCompanionAppBundleIdentifier` build setting must match the phone ID.
3. Run the **GoSki** scheme on your iPhone to install both apps, or **GoSkiWatch** for the watch alone.

To see the app with sample rides, add `-demo` to the scheme's launch arguments. `-demo -screen live` opens one screen directly; the Screenshots workflow uses this.

## Layout

| Folder | Contents |
| --- | --- |
| `GoSkiKit` | Ride engine, detectors, storage, GPX. Plain Swift with tests: `swift test --package-path GoSkiKit` |
| `Shared` | Sensors, Health, watch–phone sync and design, used by both apps |
| `GoSki` | iPhone screens |
| `GoSkiWatch` | Watch screens |

New files added to these folders are picked up by Xcode automatically.

## Know before you rely on it

- Jump, fall, turn and tow thresholds (`Detectors.swift`, `Tow.swift`) come from physics and simulated rides. They need tuning with real ones.
- Fuel is an estimate from speed. It doesn't read the ski's gauge.
- PWC Tracker marks positions; it does not call for help. It is not safety equipment.
- Conditions come from [Open-Meteo](https://open-meteo.com/), whose free API is for non-commercial use. A location rounded to about 1 km is sent. Get a paid plan or switch to WeatherKit before charging for the app.

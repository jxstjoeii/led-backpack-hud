# Backpack iPhone app

Runs the backpack while the phone is locked in your pocket. Each button puts one screen on the backpack: speed, song, speed and song, your own text, a GIF, or the QR code. Speed, song, and text can be any color or rainbow. The brake light works over all of them.

Needs iOS 16 or newer.

## Install from Windows

1. On the repo's **Actions** tab, open the newest green **iPhone app** run. Sign in to GitHub, download **BackpackHUD** under Artifacts, and unzip it to get `BackpackHUD.ipa`. GitHub keeps the download for 90 days. After that, run the workflow again.
2. Install [Sideloadly](https://sideloadly.io) and the versions of iTunes and iCloud it asks for. The Microsoft Store versions do not work with it.
3. Plug in the iPhone and tap **Trust**. Drag the IPA into Sideloadly, enter your Apple ID, and press **Start**.
4. On the iPhone, open Settings, General, VPN & Device Management, and trust your Apple ID.
5. In Settings, Privacy & Security, turn on **Developer Mode**. The phone restarts.

With a free Apple ID the app stops opening after 7 days. Install it again with the same Apple ID and your settings stay. A paid developer account makes that a year.

## First ride

1. Close Bluefy and LOY SPACE. The backpack talks to one app at a time.
2. Tap **Connect backpack**, pick yours, and allow Bluetooth, Location, and Motion. Leave Precise Location on.
3. Lock the phone. The panel should keep scrolling.

Swiping the app closed stops it. If the backpack goes out of range, the app keeps trying for 10 minutes. GPS runs the whole time it is connected, so tap **Disconnect** when you are done.

## Spotify

In the [Spotify dashboard](https://developer.spotify.com/dashboard), open the app you made for the web page and add this redirect URI next to the old one:

```
backpackhud-login://callback
```

Then open Setup in the iPhone app, paste the Client ID, and sign in.

## Working on it

`project.yml` makes the Xcode project (`brew install xcodegen && cd ios && xcodegen`). Every push that touches `ios/` runs the tests and builds the IPA. The tests compare each packet with the ones `yskj.js` makes. After changing `yskj.js` or the font, run `node ios/make-fixtures.js`.

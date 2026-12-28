# YSKJ Backpack HUD

Phone page for the 64×64 LOY / YSKJ LED backpack (`YS…` over Bluetooth). Open `index.html` in Chrome. Web Bluetooth needs a secure page, so serve this folder instead of opening the file directly:

```bash
python -m http.server 8080
```

Then on the phone open `http://<this-pc>:8080/` (Chrome treats that as a secure-enough context only for localhost; for a phone, use Chrome’s Web Bluetooth on an `https://` host, or desktop Chrome at `http://localhost:8080/`).

The folder is a static site. GitHub Pages, Netlify, and Cloudflare Pages can host it with no server. The phone build already used for Bluefy is `https://jxstjoeii.github.io/led-backpack-hud/`. The Spotify redirect URI has to be that exact address.

## What the page does

- Connects to a backpack whose name starts with `YS`.
- Mirrors the 64×64 speed and track preview onto the panel while the page stays connected.
- Now playing follows Spotify. Create a free app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard), add the page's redirect URI, add your account under User Management while the app is in development, and paste the Client ID into Setup. The page uses PKCE, so it does not need the client secret. A line you type stays until you tap Follow Spotify.
- Flash Green lights the whole matrix for about a second.
- GPS turns the speed number into miles per hour.
- Brake Light watches GPS on its own, and the phone's motion while you were just moving. Slowing down flashes the panel red for a few seconds, including a stop that GPS reports as already 0. A speed reading the phone does not have is ignored, so a missing fix does not count as stopping.
- QR code fills the panel with a scannable code. It links to [linktr.ee/joeii.saki](https://linktr.ee/joeii.saki). A link pasted in Setup replaces it until you clear the field. Links up to about 50 characters use 2-pixel squares, and longer links use 1-pixel squares. The panel dims to brightness 6 while the code shows, because full brightness washes it out in a phone camera. The brake light still takes over. The encoder is `qrcode.js` (qrcode-generator 1.4.4 by Kazuhiko Arase, MIT).
- Keeps the phone screen on while the backpack is connected and Bluefy stays in front. Leaving the app still pauses the HUD.
- Replace Saved GIF uploads a real GIF file and leaves it looping. That deletes other clips stored on the panel, including the cat. Connecting the LOY SPACE app can copy the cat back.

The live mirror uses the same exclusive-draw command as Nyan Gear. On connect the page asks which program is playing, sends draw-begin (tag `30`, value `90`), and wipes the matrix to black. The saved clip stops compositing, and the HUD is drawn on that black. Disconnect sends draw-commit (value `65`) and plays that program again. A dim fill does not hide the clip, because the stored animation keeps drawing until draw-begin.

## iPhone app

Bluefy stops the page when it leaves the screen. The app in [ios](ios/README.md) keeps the backpack running while the phone is locked.

## Running without the phone

[PARTS.md](PARTS.md) lists the hardware for a standalone build: an ESP32-S3 controller with its own GPS, motion sensor, and battery, talking to the stock panel over the same Bluetooth protocol.

## Protocol

Service `0000fff0-…`, write `0000fff2-…` (no response), notify `0000fff1-…`. The backpack negotiates a large MTU. Packets are built in `yskj.js`.

```
AA 55 FF FF | length u16le | sno u16le | flags C1 | cmd | payload | sum u16le
```

`length` counts everything after the 4-byte header except itself (sno through the checksum). `cmd` is `2` for a command and `3` for a query. The checksum is the uint16 sum of every preceding byte.

Live frames are `rt_draw` bitmaps. Draw-begin is payload `30 01 90` and draw-commit is `30 01 65`, both command type 2. After draw-begin, a black 1-bit bitmap (every bit set, color `0,0,0`) clears the panel. Each HUD frame then sends the dark pixels in black and the lit pixels in green, in 64×16 strips. A full 64×64 bitmap does not fit in one write. Strips stay small enough for a 247-byte phone MTU. The playing program is read with query `36 00` and restored with play-single, tag `36`, mode `1`, plus program ids 1 through 59.

A stored GIF is a program upload, not a raw file write:

1. Delete every stored program (`08 02 00 FF`). Without this, the panel plays the new clip once and goes back to the previous one.
2. Program header, item header, GIF chunks, play, then a SHA-1 id.
3. Chunks go out last-to-first. Each chunk’s header records the chunk size constant; the real byte count is the length after tag `13`.
4. Wait for notify type `82` before sending the next packet. Writing the whole file without waiting drops the tail.

This panel reports model `EXYB-AS#GGMJXZ180`, firmware `V2.9.1`, and a 64×64 matrix. Brightness is 0–15.

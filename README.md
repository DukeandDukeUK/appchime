# AppChime

**Give every app its own notification sound and screen flash.**

macOS plays the same alert sound for almost every app, so when something pings you, you can't tell whether it was Slack, Mail, Messages or your calendar without looking. AppChime watches the notification banners macOS shows and, when one appears, plays a sound and flashes the screen in a color you chose for that app.

![AppChime's menu showing recent alerts, each with its app's icon](docs/screenshot-menu.png)

- **Its own sound per app.** Pick one of the macOS sounds, or choose your own audio file. AppChime copies the file into its own folder, so it keeps working if you move or delete the original.
- **Volume boost.** Each app has a volume from 10% up to 200%.
- **A colored screen flash per app.** The flash carries the app's name, so you know who it is even if you only see it from the corner of your eye. Choose from eight styles: Full screen, All edges, Top edge, Bottom edge, Left edge, Right edge, Top & bottom, and Left & right. Brightness (Gentle, Normal, Strong), duration (Short, Medium, Long) and the number of flashes (1 to 5) can be set for all apps and changed per app. Each app's settings show a small picture of its flash, and a button previews it at full size. The flash appears on every display.
- **Keyword rules.** For any app, play a different sound (and choose whether to flash) when the notification's title or body contains a word, or matches a pattern you write. Settings warns you if a pattern can't be read.
- **Recent Alerts.** The menu-bar bell lists your latest alerts with an unread count (you can hide the count). Each alert shows its app's icon, and one button groups the list by app, with a count beside each app, or shows every alert.
- **History.** Settings has a History page with your last 100 alerts, which you can search by app, title or message. Alerts cleared from the menu stay here until you press Clear History.
- **A bell that takes the app's color.** After an alert, the menu-bar bell turns into that app's color until you open the menu or switch to that app. Switching to the app also removes its alerts from the menu (you can turn this off).
- **Dismiss banners automatically.** Optionally close the macOS banner right after AppChime has alerted you, so banners don't pile up. If one app sends several messages within a second and a half, only the first plays (unless a more important keyword rule matches), and the banners that didn't play stay up. There is a general switch and a switch per app.
- **"All other apps."** A catch-all entry with its own sound and color, for apps you haven't set up.
- **Apps you haven't set up are ignored** unless you turn on "Show apps I haven't set up" (or the catch-all). Their names are still remembered and offered in Settings, so you can add them with one click.
- **Add by Name.** For iPhone apps whose notifications show up on your Mac, type the name exactly as it appears at the top of the notification.
- **Message preview, off by default.** Turn on "Include message preview" to keep the title and the start of the message in the menu and History. Turning it off hides any text saved earlier, and a button erases it.
- **Start at login.**
- **Gentle on the battery.** AppChime does nothing between notifications: macOS wakes it when a banner appears. A light self-check runs every 20 seconds while you are using the Mac and every 5 minutes when you are away, and it stops while the display sleeps.

![AppChime settings for one app, with Test Sound and a small picture of its screen flash](docs/screenshot-settings.png)

![Recent Alerts grouped by app: one row per app, with a count beside each app that has more than one alert](docs/screenshot-menu-grouped.png)

![The History page in Settings, listing recent alerts](docs/screenshot-history.png)

![A screen flash in the app's color](docs/screenshot-flash.png)

## Requirements

- A Mac running **macOS 14 (Sonoma) or later**, Apple Silicon or Intel.
- Each app's notifications must be set to show **banners** in macOS notification settings. AppChime can only react to banners that macOS actually shows.

## Install

1. Download the latest **AppChime-x.y.z.dmg** from [Releases](../../releases) and open it.
2. Drag **AppChime** onto the **Applications** folder.
3. Open AppChime. A bell appears in the menu bar.
4. Click the bell and press **Ask for permission**. macOS opens the Accessibility settings, where you switch AppChime on. AppChime needs this to see the notification banners.
5. Click the bell, choose **Settings…**, then **Add App…** and pick an app. Choose its sound and color, and press the test buttons to try them.

## Hearing two sounds?

AppChime adds its sound on top of the app's own. If you hear both, turn off that app's notification sound in macOS notification settings, and keep banners on.

## What it can't do

- It only reacts to real macOS banners. If an app's banners are turned off, or a Focus hides them, there is nothing for AppChime to react to.
- Apps that play their own built-in sounds (not through macOS notifications) can't be changed.
- It can't be on the Mac App Store, because App Store apps aren't allowed to read other apps' banners.

## Privacy

Everything stays on your Mac. AppChime makes no network connections at all. It reads a banner's app name and text only to pick the right sound and match your keyword rules. The message text is saved only if you turn on "Include message preview". Your settings and alert history live in `~/Library/Application Support/AppChime/`, and any sound files you add are copied into a `Sounds` folder there.

## Alerts from scripts

Any script can trigger an alert with a link:

```
open -g "appchime://alert?app=Visual%20Studio%20Code&title=Build%20finished"
```

The app name must match an entry you've set up. You can add `&body=` with more text. This is handy at the end of a long-running script, or to get a sound and flash when a coding assistant is waiting for you.

## Build from source

You need the Xcode command line tools.

```
./build.sh            # builds build/AppChime.app
./build.sh install    # also copies it to /Applications
```

The script signs the app with the first "Developer ID Application" certificate in your keychain. Set `APPCHIME_SIGN` to use a different signing identity. With no certificate (or `APPCHIME_SIGN=-`) it makes an unsigned local build, which needs the Accessibility permission granted again after each rebuild. `Tests/main.swift` is a self-check of rule matching, bursts of alerts and the saved history (the comment at its top says how to run it). `make-icon.swift` draws the app icon, `scripts/make-screenshots.sh` redraws the pictures on this page from made-up demo data, and `release.sh` makes the notarized disk image.

## License

MIT

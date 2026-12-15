# Chill Dock

Your Dock stays on the screen you pick.

Got more than one screen? Then you know the move. You drift to the bottom of the wrong monitor and the Dock packs its bags and moves over there. Chill Dock tells it to stay put.

**[Download Chill Dock](https://github.com/LukeThorssen/chill-dock/releases/latest/download/ChillDock.zip)**

Free. macOS 13 or later. Apple silicon and Intel. Under 100 KB.

## Setup

1. Unzip it and drag **Chill Dock** into Applications.
2. Open it. macOS will grumble because it's not from the App Store. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
3. Allow **Accessibility** when it asks. That's how it keeps an eye on the mouse.

A little Dock icon shows up in your menu bar. You're done.

## The menu

It lives in your menu bar. That's the whole thing.

<img src="docs/menu.svg" width="348" alt="The Chill Dock menu in the menu bar: a list of screens to keep the Dock on, Lock Dock, Open at Login and Quit Chill Dock">

- **Pick a screen.** Your laptop screen is the default.
- **Lock Dock.** Untick it when you want the Dock to roam free again.
- **Open at Login.** On from the start. Untick it if you'd rather not.
- **Quit.**

## How it works

macOS moves the Dock when your cursor hits the bottom edge of a screen. Chill Dock keeps the cursor one pixel short of that edge on every screen except yours. One pixel. You won't feel it.

Dock on the left or right? Same deal. And when the lock is off or only one screen is plugged in, Chill Dock switches itself off completely.

## No tracking, no nothing

Chill Dock has zero network code. No analytics, no accounts, no update checker. It can't phone home because it doesn't know the number.

The whole app is [one Swift file](Sources/main.swift) if you want to check. New versions show up on the [Releases](https://github.com/LukeThorssen/chill-dock/releases) page.

## Something off?

If the lock stops working after an update, open **System Settings > Privacy & Security > Accessibility**, remove Chill Dock with the minus button, then open the app again and allow it.

## Build it yourself

```bash
git clone https://github.com/LukeThorssen/chill-dock.git
cd chill-dock
./build.sh --install
```

You'll need Apple's Command Line Tools (`xcode-select --install`).

## License

MIT. Do what you like with it.

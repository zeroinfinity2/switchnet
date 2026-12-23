<p align="center">
  <img src="docs/images/icon.png" width="112" alt="SwitchNET app icon">
</p>

<h1 align="center">SwitchNET</h1>

<p align="center">
  <b>Better Wi-Fi, wherever you're working today.</b><br>
  A small Mac menu bar app for people on the move.
</p>

<p align="center">
  <a href="https://github.com/zeroinfinity2/switchnet/releases/latest"><b>Download for Mac</b></a>
  &nbsp;·&nbsp;
  <a href="#get-started">Get started</a>
  &nbsp;·&nbsp;
  <a href="#everyday-use">Everyday use</a>
  &nbsp;·&nbsp;
  <a href="#questions">Questions</a>
</p>

<p align="center">
  <img src="docs/images/menu.png" width="620" alt="The SwitchNET menu open under its two-arrow icon in the menu bar. It shows a strong connection to Corner Cafe, a colored signal meter, and two other saved networks nearby.">
</p>

You find a seat, open your Mac, and it clings to the weak network by the door while a better one you already use is right there.

SwitchNET watches your connection as you move. When one of your other networks would serve you better, it tells you, or switches for you. You decide which.

## Made for days like these

| Where you are | How SwitchNET helps |
| --- | --- |
| **At a cafe or shared office** | Spots when another network you use there is stronger. |
| **Moving around a big house, campus or lodge** | Moves you off a fading signal to one that reaches you better. |
| **Between places, with only your phone** | Offers your phone's hotspot when nothing better is around. It always asks first, because hotspots use cellular data. |
| **Back in range of your Wi-Fi** | Can take you off your hotspot and back onto a saved network, to save data. |

**Your networks stay your business.** There are no accounts, ads or tracking. Your passwords stay in your Mac's Keychain.

## Get started

You need a Mac with an Apple chip (M1 or later) and macOS 14 or later. Setup takes four steps, best done before you head out.

### 1. Install SwitchNET

1. Download the `.dmg` file from the [latest release](https://github.com/zeroinfinity2/switchnet/releases/latest).
2. Open it and drag **SwitchNET** onto **Applications**.
3. Open SwitchNET from your Applications folder. macOS will block it the first time.
4. Go to **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to SwitchNET.

> **Why does macOS block it?** Apple hasn't checked this app through its paid notarization program, so macOS asks you to confirm that you trust it. You do this once for each version. The code is all here if you'd like to look, or [build it yourself](docs/details.md#build-from-source).

### 2. Let it see your networks

SwitchNET has no Dock icon. Look for **two arrows** in the menu bar at the top of your screen. The menu opens by itself the first time.

<p align="center">
  <img src="docs/images/first-launch.png" width="460" alt="The menu on first launch, titled One step to get started, with an Allow Access button.">
</p>

Click **Allow Access…** and say yes when macOS asks about your location. macOS only shows Wi-Fi names to apps with this permission. SwitchNET doesn't collect your location.

### 3. Add your Wi-Fi passwords

Your Mac remembers Wi-Fi passwords but doesn't share them with apps, so SwitchNET needs its own copy to switch for you. You add each one once.

1. Click the two arrows, then **SwitchNET Settings…**, then **Passwords**.
2. Click **Add Password…** next to each network you use.

<p align="center">
  <img src="docs/images/passwords.png" width="620" alt="The Passwords section of Settings. Four networks are marked Saved, and Lakeside Lodge has an Add Password button.">
</p>

Can't remember a password? Copy it from your Mac:

1. Click **Open Wi-Fi Settings**.
2. Click the **…** button next to the network and choose **Copy Password**.
3. Come back, paste it, and click **Save Password**.

<p align="center">
  <img src="docs/images/add-password.png" width="460" alt="The window for adding a password, with steps for copying it from Wi-Fi Settings.">
</p>

**Add at least two networks.** To switch for you, SwitchNET needs the password for the network you're on as well as the one you're going to, so it can take you back if something goes wrong. Add your phone's hotspot too.

### 4. Choose how much it does for you

Go to **Settings › Switching** and pick one:

<p align="center">
  <img src="docs/images/switching.png" width="620" alt="The Switching section of Settings, with Monitor Only, Stay Connected and Automatic. Stay Connected is selected.">
</p>

- **Monitor Only** suggests better networks and leaves the switching to you. This is how it starts.
- **Stay Connected** switches when your signal turns weak, or when saved Wi-Fi can replace your hotspot. **A good choice if you move around a lot.**
- **Automatic** also switches when another of your networks is clearly better, even if the one you're on is fine.

Want to switch with one click? Turn on **Show Switch buttons in the menu**, just below.

Two more things worth turning on in **Settings › General**: **Open SwitchNET when you log in**, and **Notify me about better networks and switches**.

## Everyday use

### Check your signal

Click the two arrows. The bar fills from red to green as your signal gets stronger, and the word beside the network name sums it up: **Strong**, **Good**, **Weak** or **Very weak**. Trying to find the best seat? Leave the menu open and watch the bar as you move. It updates about every 5 seconds.

When your signal turns weak, the two arrows in the menu bar change to a Wi-Fi symbol with an exclamation mark, so you can tell without opening the menu.

### Switch to a better network

When SwitchNET finds a better network, it says so at the top of the menu. With Switch buttons on, one click takes you there. If it doesn't work out, your Mac goes back to the network you were on.

<p align="center">
  <img src="docs/images/suggestion.png" width="460" alt="The menu showing a weak signal at Corner Cafe, a suggestion that Shared Desk 5G should be more reliable, and a Switch button.">
</p>

### Fall back on your phone

When your Wi-Fi is weak and none of your other networks can help, SwitchNET offers your phone's hotspot if it's in range. Click **Switch** to use it, or **Not Now** and it won't ask again for 30 minutes.

<p align="center">
  <img src="docs/images/hotspot.png" width="460" alt="The menu showing a very weak signal and asking whether to use Sam's iPhone hotspot, with Switch and Not Now buttons.">
</p>

Your phone's hotspot needs to be on and saved in SwitchNET, just like any other network. If it doesn't show up, choose it in your Mac's Wi-Fi settings to wake it.

### Going somewhere new

1. Join the new network once from your Mac's own Wi-Fi menu.
2. Click the two arrows, then **Add Password…** if you see it next to the network, or add it in **Settings › Passwords**.

SwitchNET includes it from then on, and next time you visit too.

### Take a break from switching

On a call and don't want anything to change? Click **Pause** in the menu and choose how long.

## Questions

**Will it join networks I've never used?**
No. It only uses networks already saved on your Mac.

**Does it work with hotel and airport Wi-Fi?**
It depends on the network. If it has an ordinary Wi-Fi password, yes. SwitchNET can't switch to networks without a password, networks that only allow WPA3, or work and school networks that ask for a user name. It also can't fill in the sign-in page some places show in your browser, or tell that a network has no internet. If it moves you to one that doesn't work, go back to the network you were on. SwitchNET won't suggest the other one again for a day.

**Will it drop my call?**
Changing networks interrupts your connection for a few seconds, so click **Pause** before an important call. SwitchNET also limits itself to 3 automatic switches in 30 minutes, and waits 5 minutes after you change networks yourself.

**What about my VPN?**
SwitchNET won't change networks while it detects a VPN. It can't recognize every VPN, so click **Pause** if you're not sure.

**It isn't switching for me. Why?**
Check that you've chosen **Stay Connected** or **Automatic**, that it isn't paused, and that both networks show **Saved** in **Settings › Passwords**. If a switch failed, the menu says why.

**How do I update it?**
Quit SwitchNET, download the new version and drag it over the old one. Your settings and passwords stay. macOS may ask you to choose **Open Anyway** and allow access again. If **Settings › Passwords** shows **Allow…** next to a network, click it and choose **Always Allow**. Automatic switching waits until you do.

**How do I quit it?**
Click the two arrows, then the **•••** button at the bottom.

Something not working? [Open an issue](https://github.com/zeroinfinity2/switchnet/issues) and say what you saw. **Export Diagnostics…** in **Settings › Advanced** saves a file you can attach. It leaves out network names.

## For the curious

- [SwitchNET in detail](docs/details.md): how it decides, developer mode and building from source
- [How passwords are stored](docs/credential-storage.md)
- [What's new](CHANGELOG.md) and [what's planned](ROADMAP.md)

## Credits

Created by zeroinfinity2. Dedicated to Meghan, my moon and stars.

Released under the [MIT License](LICENSE).

<sub>The networks in these pictures are made up.</sub>

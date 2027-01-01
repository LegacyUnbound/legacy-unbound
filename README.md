# Legacy Unbound for Hailstone

What you need to play on **Legacy Unbound** with [Hailstone](https://github.com/projecthailstone/hailstone-client):

- **legacy-unbound** lets Hailstone log in to the server, and has windows for the server's guide, loot and quest rewards.
- **nms**, made by Project Hailstone, answers the server's check at the login and brings the vault and the pet commands.
- **rof2-ui** gives Hailstone the look of the original RoF2 client, with the server's own pages in it, such as the Bonds and Journey tabs. You need it too.

One link installs all three. Hailstone shows a card for each, one after the other, because it keeps scripts, plugins and interfaces apart.

## What you need

- [Hailstone](https://github.com/projecthailstone/hailstone-client/releases/latest) 0.7.8-beta or newer, on Windows 10 or 11 with a graphics card that has Vulkan 1.3
- A Project Triune account to log in with
- Your own EverQuest RoF2 client folder. It is not here, and we cannot give you one.
- The [NMS Patcher](https://nms.eq-emulator.com). It brings everything the server uses that a plain RoF2 client lacks, such as spells, models and zones.

## Install

1. Put the newest NMS Patcher in your RoF2 folder and start it. Patch with the **LIVE** Project Triune patch.
2. Click **GLYPH**, type **13**, and patch again with the **LIVE** Glyph patch.
3. Close the patcher. **Don't install Hailstone from its Hailstone tab for now:** that version is older than the one on GitHub.
4. Download the **windows-x64** zip of [Hailstone](https://github.com/projecthailstone/hailstone-client/releases/latest), unzip it into its own folder
   (not Program Files) and start `hailstone.exe`. If it closes right away, install
   [Microsoft's Visual C++ runtime](https://aka.ms/vs/17/release/vc_redist.x64.exe) first.
5. Pick the EverQuest folder you just patched and press **Continue**, then **Next**.
6. Type in the server. Address: `eq-emulator.com`, port `5999`. Name: `Legacy Unbound`. Press **Next**, then **Skip setup**.
   (If you already use Hailstone: pick **+ Add a server** in the server list instead.)
7. Open **Add-ons** at the top, paste the address of this page into the link box and press **Look**.
8. Press **Install** for legacy-unbound, and again on the card for nms.
9. The last card is for rof2-ui. Press **Install** there too, even though the card says to install it only if you want it. Then turn it on: open **Settings**,
   pick **RoF2** next to **Interface**, press **Done** and then **Quit**.
10. Start `hailstone.exe` again. If the welcome screen shows again, press **Next** twice. Log in with your Project Triune account and pick
    **Legacy Unbound [Glyph]**.
11. The first time you are in the game, type `#optout` in the chat and click **Yes, Opt Me Out**. You need it once for your whole account.
    The server holds everyone who does not start from the NMS Launcher, and Hailstone does not.

When there is a new patch, patch **GLYPH 13** again.

**Used our old Legacy Unbound Patcher?** It is retired. In your Hailstone folder, open `servers`, then your Legacy Unbound folder, and delete the `assets`
folder in it, because Hailstone uses those old files first. Then start at step 1.

**The login waits for ten seconds before the character list comes up. That is normal.**

## What the login add-on does

Hailstone sends its login the moment the login server says yes, together with a greeting of its own. Legacy Unbound closes
the connection on some of those logins. The add-on holds that one message for ten seconds and takes the greeting out.

- It does this on Legacy Unbound only. On every other server it does nothing.
- It never stores or shows your account name or password.
- It never delays a change of zones, only the login itself.

## The guide

On Legacy Unbound, press the **EQ** button and pick **Plugins > Legacy Unbound Guide**, or say `#guide`. Every page is listed on
the left: click one to read it. `/luguide` opens it too, so you can put it on a hot button.

## Loot and rewards

What your kills leave is offered in a loot window: keep, sell, bank, put in the vault, destroy or pass on, by hand or by your own
rules for each item. `/myloot` opens it. When a quest lets you choose a reward, a second window shows the choices.

## Permissions

The add-on asks for six: to read the game state (which server this is), to see and send packets, to run at the login, to draw
windows, to run commands (Hailstone's name for adding `/luguide` and `/myloot`), and to act in the game (for the loot window).

## Update

Paste the address of this page into **Add-ons** again and press **Look**. That way Hailstone also offers nms and the new rof2-ui.
Version 1.1.0 asks for three more permissions than 1.0.0: windows, commands and actions, for the guide, loot and reward windows.

## Something does not work?

- **"lost the connection to the world server":** try once more. If it happens again, look in **Add-ons > My add-ons** that
  legacy-unbound is **Enabled**, and that the server is up. If it still happens, pick **Modern** next
  to **Interface**, log in, and pick **RoF2** again in the game: on a slow computer, loading RoF2 can keep the add-on from starting in time.
- **"You must launch the game through the NMS Launcher", or you are being moved to the Bazaar:** type `#optout` and click **Yes, Opt Me Out**.
- **The windows look like Modern:** pick **RoF2** in **Options > Interface > User Interface**.
- **Spells or abilities have wrong names or are missing:** patch **GLYPH 13** again in the NMS Patcher.
- Anything else: open an issue, or ask on the Legacy Unbound Discord. Please blank out names you would rather not share.

## Licence

GNU General Public License, version 2 only: see [LICENSE](LICENSE). EverQuest is a registered trademark of Daybreak Game
Company LLC, which has nothing to do with this add-on or the server.
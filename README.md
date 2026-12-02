# SandFly scripts

This repository is replaced by the SandFly directory. To find and install scripts, go to **Scripts** > **SandFly directory** in SandFly settings. To share a script, upload it to the directory. See [Scripts and custom labels](https://github.com/aaron-gh/SandFly/blob/master/docs/user-guide/en/20-scripts.md) in the SandFly user guide.

## Scripts in this repository

Lua scripts for the [SandFly](https://github.com/aaron-gh/SandFly) screen reader for Android. This repository is in SandFly's script sources by default, under **Scripts** > **Script sources**. How to write scripts is in [Writing SandFly scripts](https://github.com/aaron-gh/SandFly/blob/master/docs/scripting.md).

| Script | App | Does | Author |
|---|---|---|---|
| `dialect-keypad.lua` | Dialect | Keys activate when the finger lifts, and long-press after a hold time. | Aaron Hewitt |
| `google-messages-actions.lua` | Google Messages | Pin, Mark as unread, Archive, Delete, Snooze, Block and Add contact are in each conversation's Actions menu. | Surendra |
| `keyboard-voice-gesture.lua` | All apps | While the keyboard is open, a two-finger double tap presses the keyboard's voice typing key. | Surendra |
| `keyhub-keys.lua` | Keyhub | On the home screen, every key goes to Keyhub, which moves focus itself; SandFly reads the item it moves to. | Aaron Hewitt |
| `openbubbles-messages.lua` | OpenBubbles | Each message in a chat is one item: sender, content, link preview, the message it replies to and its reply count. Dates are separate items and contact initials are left out. Mark Unread, Pin, Mute and Delete are in each conversation's Actions menu. | Aaron Hewitt |
| `whatsapp-messages.zip` | WhatsApp | Each message in a chat is one item: sender, content, the message it replies to, and time. Its buttons are in its Actions menu. In the chats list, swiping skips each chat's photo, which opens the profile from the chat's Actions menu. Commands record or send a voice message and go to the unread and the newest messages of a chat, and settings read each chat with its unread count first and the voice message button by a short name. The source is in `whatsapp-messages/`. | Aaron Hewitt, Muhammad |
| `youtube-actions.lua` | YouTube | Swiping skips the items in each video, mix, playlist, comment and reply. They are in its Actions menu. The keyboard shortcuts of YouTube on the desktop control the player. | Aaron Hewitt |

Each script ends with SandFly's signature, which SandFly checks before installing it: the install dialog says **Signed by SandFly.** for these scripts, wherever the file came from, and says so if a file was changed after signing. A changed script is signed again with `tools/sign_script.py` from the SandFly repository, which needs SandFly's signing key. SandFly updates these scripts without asking only when the new version is signed.

The scripts are under the Apache License 2.0. See [LICENSE](LICENSE).

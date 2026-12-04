# PantherAC for Godot 4

Godot 4 add-on for [PantherAC](https://pantherac.pages.dev/en/), a server-side anti-cheat for PC games. Protection runs in a small launcher next to your game, so the game needs no GDExtension and no native code. This add-on tells the game what the launcher decided: whether protection is on, why a player was refused, and the appeal code they quote to support.

[Русская версия](README.ru.md)

- Windows 10 and 11, x64.
- Runs in user mode, without a kernel driver.
- Verdicts come from your PantherAC server, not from the player's machine.
- The launcher window is in Russian for now. The [player help site](https://pantherac.pages.dev/en/codes) is in English and Russian.

## How a launch works

```text
player ─▶ panther-launcher.exe
            1. splash screen with your game's art
            2. opens a session on the PantherAC server (public client key)
            3. checks the machine: Secure Boot, TPM 2.0 attestation, IOMMU,
               VBS/HVCI, hashes of the game's exe and .pck
            4. server says allow ─▶ the game starts suspended, its memory is
               closed to other programs, then it runs
               server says kick  ─▶ a window with the error code and the appeal
                                    code; the game does not start
            5. reports every 15 s while the game runs
            6. game closed ─▶ session ends
```

While the game runs, the launcher watches it from outside: executable memory outside modules, manually mapped DLLs, injected threads, debuggers, speedhacks on the timing functions, hardware breakpoints, proxy DLLs such as `version.dll` in the game folder, and cheat tools running next to the game. Overlays from Steam, Discord, OBS, NVIDIA, AMD and other signed vendors are allowed.

## What is in this repository

| Path | Goes to | Purpose |
|---|---|---|
| `addons/pantherac/` | `res://addons/pantherac/` | The `PantherAC` autoload and the editor plugin that registers it |
| `examples/panther-launcher.json` | next to `panther-launcher.exe` | Launcher settings |

`panther-launcher.exe` (the launcher) and `panther-agent.exe` (build hashes and self-tests) come with your PantherAC plan. They are not in this repository.

## Install

1. Copy `addons/pantherac` into your project.
2. Open **Project → Project Settings → Plugins** and enable **PantherAC**. This adds the `PantherAC` autoload.
3. Export the game, then put `panther-launcher.exe`, `panther-launcher.json` and your banner image next to the game's exe.
4. Players start `panther-launcher.exe`: point your store's launch option at it. Keep its file name, because `relaunch_through_launcher()` looks for it.

## Launcher settings

```json
{
  "title": "My Game",
  "game": "mygame.exe",
  "args": [],
  "server_url": "https://CHANGE-ME.example.com",
  "client_key": "pc_CHANGE_ME",
  "server_key": "CHANGE_ME",
  "banner": "launcher-banner.jpg",
  "offline": "allow",
  "on_kick": "notify",
  "protect_process": true,
  "help_url": "https://pantherac.pages.dev/en/codes"
}
```

| Field | Values |
|---|---|
| `client_key` | A public client key from your server. It can only open a session. Never put server or admin keys in a game build |
| `server_key` | Required. The server's public signing key. The launcher checks every server reply against it, so a fake server, a proxy or a `hosts` entry cannot answer for yours (`HERMES-408`) |
| `banner` | Splash image, JPEG, PNG or BMP, 1120×380. The launcher does not print the title, so put it in the art |
| `offline` | `allow`: server unreachable, the game starts with `PANTHER_STATE=offline`. `block`: it does not start |
| `on_kick` | `notify`: the game learns the verdict through this add-on and decides what to show. `close_game`: the launcher closes the game and shows the reason |
| `protect_process` | `true` (default): the game's memory is closed to programs run without admin rights. This also blocks injected overlays and Windows crash dumps |
| `help_url` | Help page for the error codes. The **Подробнее** (Details) button opens it on the code, e.g. `…/codes#AEGIS-101`. Empty: no button |

A player can edit `panther-launcher.json`. To stop that, the settings can be built into the launcher; ask for such a build with your plan.

## In GDScript

```gdscript
func _ready() -> void:
	# An exported game started without the launcher restarts through it.
	if not OS.has_feature("editor") and not PantherAC.started_by_launcher():
		if not PantherAC.relaunch_through_launcher():
			get_tree().quit()
		return
	PantherAC.violation.connect(_on_violation)
	PantherAC.protection_lost.connect(_on_protection_lost)

func _on_violation(action: String, _messages: Array) -> void:
	# Lines like "AEGIS-101 · Secure Boot is off. …", the appeal code
	# and a link for a "Details" button (empty without help_url).
	var codes := PantherAC.get_error_codes()
	show_blocked_screen(PantherAC.get_hint_lines(), PantherAC.get_appeal_code(),
		PantherAC.get_help_url(codes[0] if codes.size() > 0 else ""))

func _on_protection_lost() -> void:
	show_blocked_screen(["%s · The launcher stopped responding" % PantherAC.CODE_PROTECTION_LOST],
		PantherAC.get_appeal_code(), PantherAC.get_help_url(PantherAC.CODE_PROTECTION_LOST))
```

| Member | What it gives |
|---|---|
| `started_by_launcher()` | The game was started by the launcher, online or offline |
| `is_protected()` | The launcher is alive and reporting |
| `is_allowed()` | Protected and the verdict is `allow`. Always true in the editor |
| `get_action()`, `get_verdict()`, `get_trust()` | The server's decision: `allow`, `kick` or `ban`; verdict; trust 0–100 |
| `get_error_codes()`, `get_hint_lines()`, `get_messages()` | Why the player was refused. Hidden checks arrive only as `ARGUS-500` |
| `get_appeal_code()` | The code a player sends to support, e.g. `D857-2A8B-C1F0` |
| `get_help_url(code)` | The help page opened on that code |
| `relaunch_through_launcher()` | Restarts the game through the launcher |
| `forbidden_arguments()` | Engine switches such as `--script`, `--time-scale` or `--debug`. Godot 4 hides most of them from scripts, so their effects are checked too |
| `has_override_file()` | An `override.cfg` next to the exe, which can replace project settings |
| signals `status_changed`, `violation`, `protection_lost` | Changes of the launcher's status |

Codes the game shows itself: `CODE_FORBIDDEN_ARGS` (`DAEDALUS-302`), `CODE_NO_LAUNCHER` (`DAEDALUS-307`), `CODE_PROTECTION_LOST` (`HERMES-407`), `CODE_HIDDEN` (`ARGUS-500`).

## Error codes

Every refusal has a code from one of seven families: AEGIS 1xx platform, THEMIS 2xx TPM, DAEDALUS 3xx files and launch, HERMES 4xx connection, ARGUS 5xx hidden checks, NEMESIS 6xx bans, HEPHAESTUS 7xx drivers. Codes never change between versions. Steps for players: [pantherac.pages.dev/en/codes](https://pantherac.pages.dev/en/codes).

## After each export

```powershell
.\panther-agent.exe build-hashes .\build\mygame.exe
```

Paste the output into the `[builds]` section of your server policy. A changed exe, pack or DLL next to the exe is then reported as `build.unknown`.

## Limits

- This add-on runs inside the game, and a player can patch it out together with the pack. Use it to tell players what to fix and to gate menus. Anything that matters (matchmaking, leaderboards, online progress) must be decided by your server, which asks PantherAC about the session.
- Pack hashes catch a modified game only when the server knows the right hashes.
- Memory protection does not stop a program run as administrator. The launcher's handle checks see it; only a kernel driver would stop it.

## Tested

With Godot 4.7.2 (headless): the modes without the launcher, offline and protected; a `kick` verdict from the status file; a status file from another session; `protection_lost`; appeal code and help link; `forbidden_arguments()` with `--time-scale`, `-d`, `--debug-collisions` and `--debug-paths`; enabling and disabling the plugin.

## Getting PantherAC

Small indie games, up to 1,000 players a month, are free. Plans and prices: [pantherac.pages.dev/en/connect](https://pantherac.pages.dev/en/connect). Requests: Commerce.PantherAC@proton.me.

## License

The add-on in this repository is under the [MIT License](LICENSE). The launcher, agent and server are not open source.

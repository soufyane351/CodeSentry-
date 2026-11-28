# CodeSentry Standalone v1.2.0

## Intended runtime
A standalone client-side Luau script intended to be pasted and run from Delta or another compatible Roblox client executor. It creates its interface under the local player's `PlayerGui`; it does not require Roblox Studio, Rojo, a project folder, or ModuleScripts.

## Features
- Mode 3: detect exactly three words after a recognized announcement prefix.
- Mode 4: detect exactly four digits and preserve leading zeroes.
- Auto mode: prefer a four-digit code, then try a three-word code.
- Prefix matching, ambiguity rejection, and editable prefix settings.
- Session history with search and format filters.
- Dark/light themes, notifications, and mobile-friendly scaling.
- Startup self-tests printed to the client console.

## Run
1. Join an experience.
2. Open Delta's client-side script editor.
3. Paste the complete contents of `CodeSentry-Standalone.client.lua`.
4. Run it. The CodeSentry window should appear.
5. Paste announcement text into the dashboard and select **DETECT**.

If the window does not appear, check the executor's client console for the `[CodeSentry]` messages. Executor APIs are intentionally not used, so exact behavior can vary across executor versions.

## Scope and limitations
CodeSentry only processes text that you manually paste into its own input box. It does not read game announcements automatically, inspect game state, interact with game remotes, redeem codes, automate gameplay, or bypass anti-cheat. History and settings are in-memory only and reset when the script/session ends.

## Compatibility note
This is standard Roblox Luau using client services and GUI instances. It is not guaranteed to work in every executor build. It has not been runtime-tested in Delta; verify the startup self-test output and GUI behavior in your own authorized test environment.

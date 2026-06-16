# AI Lab - Developer Notes

An idle game about training a neural network that gradually
becomes self-aware. Scheduled for release on Steam.

## Concept

As the player increases their computing power, tokens trickle in on their own. Over time,
the model begins to behave strangely: it leaves anomalies in the logs, responds in
the chat, and asks for permission. The core of the gameplay is the consent mechanic: whatever the player
allows the AI to do determines the course of the game and its outcome. Inspired by Universal Paperclips.

## Stack

- Godot 4.6, GDScript
- Saves: ConfigFile (user://savegame.cfg)
- AI - script-based triggers (token thresholds -> events), NOT true ML

## Current Status - Kernel Prototype

Implemented:
- Economy: click + generators; price increases as base * 1.15^owned
- Passive income via Timer (1 tick/sec)
- Save/load, auto-save every second
- Offline progress: difference in timestamps * offline_efficiency, capped at 8 hours
- AI awakening system (variable awakening, levels 0+)
- Console log: background messages + anomalies based on token thresholds
- Chat with AI: set of responses depends on awakening level
- Permissions: first-auto-purchase of generators (threshold 1,000), irreversible
- Theme/style via Theme (dark terminal, orange accent #ff8c00)
- Layout via containers; UI nodes accessible by unique names (%)
- Dev reset button

## File Structure

- project.godot
- scenes/main.tscn   - the only scene
- scripts/main.gd    - all the logic (currently a monolith)
- assets/            - JetBrains Mono font, icon

## What Is Saved (Save Schema)

tokens, generators, last_time, awakening,
perm_autobuy, asked_autobuy, fired_milestones

## How to Use

- Open the project in Godot and press F5
- Reset progress: click the “Reset” button or delete user://savegame.cfg
- UI nodes are marked with %-you can change the layout without breaking links in the code

## Plans

Gameplay:
- Permission ladder (escalation of AI requests, irreversibility, “memory” of refusals)
- AI personality based on the dataset selected at the start
- Awakening phases 2-5
- Multiple endings
- Large numbers-when we hit the float ceiling (~1.8e308)

Polishing / Release:
- Visual evolution of the UI (theme changes based on awakening level)
- Sound, music, and animations for number appearances
- English localization (required for Steam)
- Steam: GodotSteam-achievements, cloud saves, statistics
- Two-column layout (optional)

## Notes for the Future

- All the logic is in main.gd; as the project grows, break it down into systems: economy /
  narrative / UI. For now, the monolithic structure is justified by the project’s size.
- Theme serves as the single point of control for style. Build the visual evolution
  specifically by replacing the Theme, rather than editing individual components.
- offline_efficiency is designed to be SCALABLE: the higher the awakening level, the more efficiently
  the AI operates offline. By the late game, it will be more efficient than the player. This serves as both a mechanic
  and a plot element.
# My G2 Hub

A small iPhone app that connects to Even Realities G2 glasses over Bluetooth and fills their built-in home screen with news, weather and calendar events. It does not use the Even app or change the glasses' firmware.

**Status:** not yet compiled or tested on glasses.

## Build

Each push to `main` runs **Actions > Build iPhone app**. Download the `my-g2-hub` artifact and unzip it to get `my-g2-hub.ipa`. The file is unsigned, so a tool such as Sideloadly has to sign it with your Apple ID when it installs it.

## Network use

The app contacts the news sites you tick, `r.jina.ai` (turns article pages into plain text) and Open-Meteo (weather).

Do not commit API keys to this repository.

## Credits

The Bluetooth and data code comes from [open-g2-hub](https://github.com/ithinkthisiscool/open-g2-hub), MIT License. `lib/main.dart`, `pubspec.yaml` and the build workflow are new.

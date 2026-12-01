# Mixtape Builder

Voice → Apple Music playlist. "Hey Siri, build a mixtape in Mixtape Builder" → "What should I play?" → "Eminem, M.I.A. and similar artists".

Pipeline: Apple Intelligence parses the request (Private Cloud Compute → on-device → rules) → similar-mixtape check (play existing or make new) → MusicKit gathers top songs, similar artists, decade/genre playlists → your Favorites, Suggest Less, Mac stars, play/skip counts rank them → playlist lands in the **Mixtapes** folder → plays. Every mixtape is logged in-app with Play, and Recreate if deleted from Apple Music.

## First run

1. `xcodegen generate`, open the project, **Product → Clean Build Folder**, run on the iPhone. ⚠️ After editing Siri phrases, always clean first; incremental builds can ship without the Siri phrase model and Siri says "I can't build a mixtape directly within the app".
2. developer.apple.com → Identifiers → `com.jason.mixtapebuilder` → App Services → enable **MusicKit**. Without it the ratings and folder calls return 403.
3. Open the app once, allow Apple Music.
4. Settings → Siri → Apps → Mixtape Builder → confirm the shortcut is listed.
5. In-app Setup: default song count (used when you don't say a number) and the playlist folder (existing, new, or library root).

## Cloud model

Private Cloud Compute is on: `MixtapeBuilder/MixtapeBuilder.entitlements` carries `com.apple.developer.private-cloud-compute` and `project.yml` sets `PCC_ENTITLED`. Keep both together; the model crashes if the flag is set without the entitlement. Check Settings → Cloud model says **Ready**.

## Siri hangs at "What would you like…?"

iOS 27 beta Siri sometimes stalls on free-text parameter prompts. Reliable path: the **Mixtape** shortcut below (Dictate Text feeds the intent directly, no Siri prompt). Siri runs also log to Settings → Log, with a 40 s parse / 120 s build timeout instead of hanging.

## Block list

Settings → Never play: artists, songs, albums. Long-press a song in a mixtape to block it or its artist. Blocked items never enter a mixtape, even if you ask for them.

## HomePod toggle (Shortcuts app)

Create a shortcut named **Mixtape**:

1. Dictate Text (Stop listening: After pause).
2. Mixtape Builder → **Build a Mix** — Request: Dictated Text, Play right away: **off**.
3. If `Destination` of Mix **has any value**:
   - Set Playback Destination → *Living Room* (add one If per room).
4. Find Playlists where Name is `Playlist Name` of Mix → Play Music.

Then: "Hey Siri, Mixtape" → "Eminem and similar on the living room".

Fallback if Set Playback Destination is flaky: after the mix starts on the phone say "Hey Siri, move this to the living room".

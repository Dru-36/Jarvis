# Music

"Hey Jarvis, play Blinding Lights." He finds the song, plays it in the music app on this Mac, says one short line with the song under it, and goes.

## How it works

1. **The words.** Plain rules in `MusicOrder` decide whether a sentence is about music: play, pause, carry on, next, previous, what is this, louder, softer, a volume, and "that's the wrong song". The whole sentence has to fit. "Play devil's advocate" and "stop the task" are not music.
2. **The song.** A music app can play an address but usually can't search from outside. So a small Claude search looks the song up on the app's own website. It gets only the words of the request and the name of the site, has no tool but the web search, and may name only pages that the search really returned. A page that doesn't match the card's pattern is thrown away.
3. **The order.** `MusicHand` gives the app its order through macOS (Apple events). It then asks the app what is on, and he says that, not what he hoped for.
4. **The next time.** A song that was found and really played is remembered by the words it was asked for, so it starts at once. "That's the wrong song" takes it out again.

When two artists are equally known for a song he asks which, by voice or with two buttons. While anybody talks the music is turned down, and afterwards it is as loud as before, even after a crash. He closes the microphone before a song starts, so he doesn't take the singer for the owner.

## What he may do

- A spoken request is enough for music, because nothing is lost by it. Sending, deleting or buying anything in another app would need a click. None of that is built.
- The commands are a fixed list on a card, a small file. No AI writes a command, and the address of a song is handed over as a value, never as part of the script.
- macOS asks the owner once for each new build whether Jarvis may control the app. Just listening never brings up that question.
- No model is told what the music app says is playing.

## Cards

The project comes without a card, and without one he leaves music alone. A card is a JSON file with the app's name and bundle identifier, the ways its name is misheard, the site to search, the pattern of a song's page with the address made from it, and the scripts for `play`, `resume`, `pause`, `next`, `previous`, `now`, `volume` and `setVolume`. `now` returns four lines: `playing` or something else, address, title, artist. Put it in a folder and tell the build where it is:

```sh
git config jarvis.cards ~/my-cards
```

Check first whether the terms of the app and its service allow control by voice.

## Limits

- The first search for a song takes about ten seconds. It counts towards the Claude plan.
- Loud music can drown out "Hey Jarvis". The talk key always works.

<p align="center">
  <img src="Assets/ClapSky.svg" width="108" alt="ClapSky clapping hands">
</p>
<h1 align="center">ClapSky</h1>
<p align="center">
  <strong>Clap or say “Hey Skydive” to start Skydive voice on your Mac.</strong><br>
  Turn on local speech to hear new replies read aloud.
</p>
<p align="center">
  <a href="#build">Build</a> · <a href="#first-clap">First clap</a> · <a href="#hear-replies">Hear replies</a> · <a href="#permissions-and-privacy">Privacy</a> · <a href="#license">License</a>
</p>

ClapSky lives in the macOS menu bar. Choose one clap, two claps, the wake phrase, or either clap pattern together with the phrase. Clap detection and keyword spotting run on your Mac. The optional [Phonon](https://huggingface.co/gradium/phonon-40m-multilingual) integration adds spoken replies and a Quick Read window for any text.

<table>
  <tr>
    <th>Menu bar</th>
    <th>Trigger choices and Quick Read</th>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/menu.png" width="243" alt="ClapSky menu with listening paused and automatic reading enabled"></td>
    <td align="center">
      <img src="docs/images/trigger.png" width="209" alt="Five trigger choices with One Clap or Hey Skydive selected">
      <br><br>
      <img src="docs/images/quick-read.png" width="510" alt="Quick Read with sample text, automatic language selection, and voice controls">
    </td>
  </tr>
</table>

*Screenshots show the speech build with sample text. The smaller build leaves out the speech controls.*

## Build

You'll need an Apple silicon Mac, macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`). To start voice, set up [Skydive in ChatGPT](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) on macOS 26 or later. ClapSky looks for English control labels.

```sh
git clone https://github.com/paraschhugani/ClapSky.git
cd ClapSky
```

**Choose one build before opening the app.** Both commands write to `build/ClapSky.app`.

| What you want | App size on disk | Command |
| --- | --- | --- |
| Claps and “Hey Skydive” | ~20 MB | `./build.sh` |
| All triggers, spoken replies and Quick Read | ~116 MB | `./build.sh --with-phonon` after the setup below |

For speech, sign in to Hugging Face and request access on [Gradium's model page](https://huggingface.co/gradium/phonon-40m-multilingual). The model and default voice are for **noncommercial use**. Install the [Hugging Face CLI](https://huggingface.co/docs/huggingface_hub/guides/cli) and sign in with a read token for that account.

```sh
brew install hf    # Skip if hf is already installed
hf auth login
./build.sh --with-phonon
```

The first build downloads dependencies and verifies SHA-256 hashes. Subsequent builds reuse verified files in `~/Library/Caches/ClapSky-build`. The app runs without a background server. Skydive uses its own online connection.

Open `build/ClapSky.app` in Finder or run `open build/ClapSky.app`. If you prefer Applications, move it there **before** granting permissions. Use one copy to avoid confusing macOS permission prompts.

## First clap

1. Open the clapping-hands menu. Listening starts paused.
2. Choose **Trigger → One Clap or “Hey Skydive”**, then **When Detected → Detect Only**.
3. Choose **Enable Listening** and allow the microphone. Clap once, then reopen the menu to see the detected trigger and time. Try **Clap Sensitivity → High** for quieter claps.
4. Switch to **When Detected → Start Skydive Voice** and allow Accessibility. After granting it, make sure **Start Skydive Voice** is checked. Enable listening again if macOS restarts the app.
5. Clap or say **“Hey Skydive”**. Wait for Skydive's listening indicator before asking your question.

**Pause Listening** stops ClapSky's microphone. End an active Skydive session in Skydive. ClapSky pauses detection while Skydive voice is active or Phonon is speaking. Clap-only triggers skip loading the keyword model.

## Hear replies

In the speech build, enable **Read Skydive Replies** and grant Screen Recording when prompted. Keep the answer visible until the menu shows that ClapSky is reading it. The reader uses Apple Vision to recognize new text in Skydive's overlay. It skips the reply already visible when it connects. Rapid changes, diagrams or several text panels can lead to missed or incomplete readings.

- **Test Phonon Voice** plays a sample without needing a Skydive reply.
- **Quick Read** (⌃⌥⌘R) speaks typed text. Choose Auto, English, French, German, Spanish or Portuguese. The language selector also applies to automatic replies.
- **Stop Speaking** interrupts playback. Headphones help keep spoken replies out of Skydive's microphone.

## Permissions and privacy

| Permission | Why ClapSky uses it |
| --- | --- |
| Microphone | Detect claps and the wake phrase in short, in-memory buffers. |
| Accessibility | Find and operate Skydive's voice controls. Detect Only works without it. |
| Screen Recording | Read visible Skydive overlay windows for automatic speech. Quick Read and wake detection work without it. |

ClapSky processes microphone data and overlay images locally in memory. Playback uses a private temporary WAV file, deleted after loading. Reply text is passed to the local `ptts` process as an argument and may be visible to other local process inspection tools. Nearby voices or recordings can trigger an online Skydive session.

### Troubleshooting

- **The menu reports a clap but voice stays closed.** Check Accessibility under **System Settings → Privacy & Security**, then try **Test Start Skydive Voice**. This tests the voice controls independently of the detector. Changes to Skydive's interface can affect automation.
- **You see a reply but hear nothing.** Try **Test Phonon Voice**. If the sample plays, check Screen Recording and look for **Watching for replies** while the Skydive overlay is visible.
- **Permissions repeat after rebuilding.** Local builds are ad hoc signed. Quit extra copies, check the entry for the current app in Privacy & Security, then reopen it. If a stale entry remains, remove only that ClapSky entry and grant access to the current copy.

## Development

Run `./Tests/run.sh` after building. The tests use synthetic claps, macOS speech samples and generated reply panels. The speech build also generates a temporary audio file without playing it. The tests need the macOS voices listed in [Tests/samples.sh](Tests/samples.sh).

In a local run, the detector passed 661 synthetic clap and noise cases. At 16, 44.1 and 48 kHz, the wake phrase matched 14, 13 and 14 of 16 positive samples respectively, with zero triggers on 80 negative clips at each rate. Real voices, microphones and rooms vary. Use **Detect Only** to check your own setup.

Contributions are welcome. For detection issues, include the macOS version, trigger setting and what the menu reported. Keep private audio, replies and access tokens out of issue reports.

## License

ClapSky's code is available under the [MIT License](LICENSE). The build downloads its dependencies separately. Gradium's [Phonon 40M Multilingual](https://huggingface.co/gradium/phonon-40m-multilingual) model and voice use [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/).

The wake detector builds on [Skywake](https://github.com/wjayesh/skywake) and [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx). [Skyvoice](https://github.com/wjayesh/skyvoice) informed the overlay reader. See [third-party notices](THIRD_PARTY.md) for details.

ClapSky is an independent project. ChatGPT and Skydive are products of OpenAI.

# Codex MIDI for REAPER

A Windows ReaScript overlay for exploring variations on a MIDI phrase. Select a passage, describe what you want to change, and compare the new take with the original while the passage loops. Your REAPER instruments provide the sound.

> “Keep the rhythm and the last note. Make the middle feel like a quiet village at dusk, with a little more movement before the final bar.”

## Maintenance and forks

I built this tool for my own music projects and am sharing it as-is. I may publish occasional updates when I need them for my own work. I don't plan to provide ongoing support, troubleshoot individual setups, review code, or review or merge pull requests. Please don't open pull requests here.

**Forks are welcome.** Feel free to adapt the overlay, publish your own version, maintain a community fork, or use it commercially under the [MIT License](LICENSE). Please keep the copyright and license notice with copies or substantial portions of the software. You don't need to send changes back to me.

## What you can do

- Vary highlighted notes, a time selection or a whole MIDI item. Switch between the original and the new take without overwriting the source.
- Compare up to eight references. Trim and preview each waveform, adjust its influence, or exclude it temporarily.
- Record a microphone or MIDI performance directly into the reference list.
- Explore tempo, chord and melody estimates locally. Optionally ask Codex about the excerpt and turn its suggestions into a MIDI prompt.
- Resume project-specific prompts, reference settings and conversations on the same computer.

See the [user guide](GUIDE.md) for recording, selection rules, reference analysis, chat and troubleshooting.

## Setup on Windows

This is the source for version 2.7.0. The header on the main panel and in the Listening Guide shows the installed version. The original setup used REAPER 7.86 on Windows x64 and Python 3.12. The scripts use Windows paths, Windows process flags and Windows audio capture. Other platforms are untested and would require changes.

1. Install [REAPER](https://www.reaper.fm/) and [ReaImGui](https://github.com/cfillion/reaimgui) with the 0.10 Lua API. Install [SWS](https://www.sws-extension.org/) for reference playback and [js_ReaScriptAPI](https://github.com/juliansader/ReaExtensions) for multi-file selection and shortcut focus handling. Restart REAPER after installing extensions.
2. Install [Python 3.10 or newer](https://www.python.org/downloads/windows/). The overlay finds Python automatically. For audio features, install NumPy in that environment. For example, with Python 3.12 run `py -3.12 -m pip install numpy` in a terminal. The scripts run in isolated mode, so user-site packages may be unavailable. Check with `py -3.12 -I -c "import numpy; print(numpy.__version__)"`.
3. For reference analysis, install [FFmpeg](https://ffmpeg.org/download.html) and make sure `ffmpeg.exe` is on your Windows PATH. For generation and optional analysis, install and sign in to the [Codex CLI](https://developers.openai.com/codex/cli/). The worker looks for the desktop app's bundled executable, then `codex.exe` on PATH. Restart REAPER after PATH changes.
4. Download **Code → Download ZIP** or clone the repository. Extract all Lua and Python files together into a writable folder, such as a new folder under **Options → Show REAPER resource path → Scripts**.
5. In REAPER, open **Actions → Show action list → New action → Load ReaScript**. Choose **Codex MIDI - Generate new take.lua** and run it. Repeat in the MIDI Editor section if you want it available there too. The other files are helpers.

If Python is missing or you have multiple installations, see [Python detection](GUIDE.md#python-detection). No script edits are required.

## Model and reasoning

Choose **Model** and **Reasoning** on the main panel or in the listening guide’s **Codex** tab. The panel checks the signed-in Codex plan and model list on opening and before each Codex request. The preferred defaults are **GPT-6.3 Astra** and **High**. If GPT-6.3 Astra is missing, the panel prefers the newest available Astra, then Sol, Terra or Luna. If High is unavailable, the panel prefers the strongest available level below High. The [project settings](GUIDE.md#model-and-reasoning) apply to MIDI generation, Codex analysis and chat.

## First variation

Select one unlocked, embedded MIDI item. Choose **Item** in the overlay, enter a direction and click **Generate new take**. Keep the selection and source take unchanged while it runs. Use **Loop selection**, **A Original** and **B Variation** to compare the result. Save the project normally to keep the takes.

## Privacy and usage

Generation sends the instruction, selected MIDI events, timing and any enabled musical context to Codex. **Include nearby MIDI for context** can include notes from other tracks. The local listening guide runs on your computer. Optional Codex analysis and chat send a spectrogram and musical measurements, which can reveal musical content, plus relevant recorded notes, questions and conversation context. The worker does not attach the raw audio or REAPER project. Codex requests count toward your account limits.

The overlay writes **project-state/**, **Recordings/** and **jobs/** beside the scripts. These can contain unencrypted prompts, paths, recordings, transcripts and temporary request data. Keep them private and back them up before replacing the folder. They are excluded by [.gitignore](.gitignore). Check staged files before publishing a fork.

This is an independent project. REAPER, extensions, Python packages, FFmpeg and Codex are separate dependencies and are not bundled.

## Automated tests

The development tests use Python and Lupa (Lua 5.4). They run offline without starting REAPER. From the repository root in Windows PowerShell, run the following commands once to set up the test environment and then run the last command whenever you change the overlay.

~~~powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install lupa==2.9
.\.venv\Scripts\python.exe -I -B -m unittest discover -v
~~~

The ID audit runs the overlay's drawing code with simulated ReaImGui controls at two widths. It checks for duplicate IDs within each scope and includes a regression test for the Harmony tab and checkbox. Extend [the fixtures](tests/widget_ids.lua) for new controls and screen states. Test mouse behavior separately in REAPER.

To check each proposed update to main automatically in a standard checkout, copy [the pre-push hook](tests/pre-push) to .git/hooks/pre-push. If a hook is already configured, integrate the check into it instead of replacing it. The hook tests a temporary copy of the outgoing commit and stops the push on failure. These tools are optional for people who only use the overlay.
